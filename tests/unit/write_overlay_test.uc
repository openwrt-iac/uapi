let t = require('harness');
let ubus = require('bus');
let fs = require('fs');
let fx = require('resource_fixtures');
let handler = require('handler');

// A keyword under x-uapi-write, or in openapi_write_conditional, narrows only the request schema.
// The handler checks the first against what a request sends, and nothing at runtime reads the
// second, so it holds only while validate() refuses the same values. A value at the bound passes
// either way.

function set_path(obj, parts, value) {
	let out = { ...(type(obj) == "object" ? obj : {}) };
	out[parts[0]] = (length(parts) == 1) ? value : set_path(out[parts[0]], slice(parts, 1), value);
	return out;
}

function errors_on(mod, c, o, value) {
	let uci = fx.world();
	if (uci[c.pkg] == null) uci[c.pkg] = {};
	uci[c.pkg][c.id] = { '.anonymous': false, ...c.section };
	let conn = ubus.stub({ uci: uci });
	let view = mod.fromUci({ '.name': c.id, '.anonymous': false, ...c.section }, conn);
	delete view.runtime;
	let v = o.element ? [ value ] : value;
	let json = set_path(view, o.parts, v);
	let sent = set_path({}, o.parts, v);
	return filter([ ...(mod.validate(json, conn, c.id, sent) ?? []),
	                ...(mod.validate_new?.(json) ?? []),
	                ...handler.check_schema_types(handler.request_properties(mod.schema_properties), sent) ],
	              (e) => e.field == o.field);
}

// One record per keyword, with where its probe goes and the field that validate() reports for it.
// An element under `items` is probed as the only element of its array, which validate() names
// `<path>[0]`. Anything nested below an element gets a record that check() refuses, rather than
// a probe that would miss it.
function bound_keywords(kws, parts, element, out) {
	for (let keyword, bound in kws) {
		let nesting = (keyword == "properties" || keyword == "items");
		if (keyword == "properties" && !element)
			for (let k, s in bound) bound_keywords(s, [ ...parts, k ], false, out);
		else if (keyword == "items" && !element)
			bound_keywords(bound, parts, true, out);
		else
			push(out, { field: join(".", parts) + (element ? "[0]" : ""), parts, element,
			            keyword: nesting ? "nested " + keyword : keyword, bound });
	}
	return out;
}

// The x-uapi-write keywords of a property and of what it nests, in the shape of the schema, so
// that bound_keywords() reads them as it reads an openapi_write_conditional.
function overlay_of(spec) {
	if (type(spec) != "object") return {};
	let km = { ...(spec["x-uapi-write"] ?? {}) };
	delete km["x-uapi-pattern-message"];
	let p = {};
	for (let k, s in spec.properties ?? {}) {
		let child = overlay_of(s);
		if (length(child) > 0) p[k] = child;
	}
	if (length(p) > 0) km.properties = p;
	let items = overlay_of(spec.items);
	if (length(items) > 0) km.items = items;
	return km;
}

function chars(n) {
	let s = "";
	for (let i = 0; i < n; i++) s += "a";
	return s;
}

function probes(keyword, bound) {
	switch (keyword) {
	case "minimum":   return { code: "out_of_range", past: [ bound - 1 ], at: [ bound ] };
	case "maximum":   return { code: "out_of_range", past: [ bound + 1 ], at: [ bound ] };
	case "maxLength": return { code: "out_of_range", past: [ chars(bound + 1) ], at: [ chars(bound) ] };
	case "enum": {
		// An enum of integers, such as sqm's verbosity, refuses a string as invalid_type instead.
		let top = null;
		for (let v in bound) if (type(v) == "int" && (top == null || v > top)) top = v;
		return { code: "not_in_enum", past: [ (top != null) ? top + 1 : "uapi_not_listed" ], at: bound };
	}
	// The one type that a request half leaves out today is the array that a read gives for a list.
	case "type":      return { code: "invalid_type", past: (index(bound, "array") < 0) ? [ [ "x" ] ] : [], at: [] };
	// No value can be derived from a regex that it accepts, so the module's own tests carry those.
	// The probes are the candidates that the regex itself refuses: a newline alone would only test
	// a control-character check, which a validate() could keep after it stopped applying the pattern.
	case "pattern": {
		let past = filter([ "x", "0", "", "\n", " ", "#", "[", "\\", "x." ], (v) => !match(v, regexp(bound)));
		return { code: "invalid_format", past: past, at: [] };
	}
	}
	return null;
}

// Some cases refuse the value for another reason, as a listen_port on a static interface is a
// conflict, so the keyword's own code only has to come from one of them.
function check(mod, cases, o) {
	let p = probes(o.keyword, o.bound);
	if (p == null || length(p.past) == 0) {
		t.assert_equal(sprintf("no probe for %s %s", o.field, o.keyword), "a probe");
		return;
	}
	if (length(cases) == 0) {
		t.assert_equal(sprintf("no fixture case for %s", o.field), "a case");
		return;
	}
	for (let v in p.past) {
		let own = false;
		for (let c in cases) {
			let errs = errors_on(mod, c, o, v);
			if (length(errs) == 0)
				t.assert_equal(sprintf("%s accepted %s %J", c.id, o.field, v), "refused");
			for (let e in errs) if (e.code == p.code) own = true;
		}
		if (!own)
			t.assert_equal(sprintf("no case refuses %s %J with %s", o.field, v, p.code), "refused");
	}
	for (let v in p.at) {
		let passes = false;
		for (let c in cases)
			if (length(errors_on(mod, c, o, v)) == 0) passes = true;
		if (!passes)
			t.assert_equal(sprintf("no case accepts %s %J", o.field, v), "accepted");
	}
}

function matches(mod, c, cond) {
	let view = mod.fromUci({ '.name': c.id, '.anonymous': false, ...c.section }, null);
	for (let k, spec in cond.if?.properties ?? {})
		if (exists(spec, "const") ? spec.const != view[k] : index(spec.enum ?? [], view[k]) == -1)
			return false;
	return true;
}

// A conditional that no fixture case meets is probed on every case with its `if` applied, once for
// each value of an enum, because a rule can miss one of them. The fixtures seed each defaulted
// field off its default, so none is, for example, an enabled access point.
function coerced(c, cond) {
	let out = [ c ];
	for (let k, spec in cond.if?.properties ?? {}) {
		if (!exists(spec, "const") && type(spec.enum) != "array") return null;
		let next = [];
		for (let o in out)
			for (let v in exists(spec, "const") ? [ spec.const ] : spec.enum) {
				let section = { ...o.section };
				section[k] = (type(v) == "bool") ? (v ? "1" : "0") : v;
				push(next, { ...o, section });
			}
		out = next;
	}
	return out;
}

t.describe('property: every request-only keyword refuses a request past it', () => {
	let found = 0;
	let files = fs.lsdir('src/resources') ?? [];
	sort(files);
	for (let f in files) {
		if (!match(f, /\.uc$/)) continue;
		let mod = loadfile('src/resources/' + f)();
		let cases = filter(fx.CASES, (c) => c.file == f);
		for (let field, spec in mod.schema_properties ?? {})
			for (let o in bound_keywords(overlay_of(spec), [ field ], false, [])) {
				found++;
				t.it(sprintf("%s %s %s", f, o.field, o.keyword), () => check(mod, cases, o));
			}
		for (let cond in mod.openapi_write_conditional ?? []) {
			// The server reads a field that a merge PATCH leaves out from the stored section, so an
			// `if` that does not require each field it names refuses a PATCH that the server takes.
			t.it(sprintf("%s requires every field of the if %J", f, cond.if?.properties), () =>
				t.assert_deep_equal(filter(keys(cond.if?.properties ?? {}), (k) => index(cond.if?.required ?? [], k) == -1), []));
			let matching = filter(cases, (c) => matches(mod, c, cond));
			if (length(matching) == 0)
				for (let c in cases) push(matching, ...(coerced(c, cond) ?? [ null ]));
			if (length(matching) == 0 || index(matching, null) >= 0) {
				t.it(sprintf("%s has a case for %J", f, cond.if?.properties),
				     () => t.assert_equal("a conditional that no case meets and that cannot be applied to one", "a case"));
				continue;
			}
			for (let field, spec in cond.then?.properties ?? {})
				for (let o in bound_keywords(spec, [ field ], false, [])) {
					found++;
					t.it(sprintf("%s %s %s when %J", f, o.field, o.keyword, cond.if?.properties),
					     () => check(mod, matching, o));
				}
		}
	}
	t.it('finds keywords to check', () => t.assert_true(found > 0));
});

// A keyword under x-uapi-read narrows only the response schema, for a form that a write takes and
// stores in another one, so the published response must carry it and a read must never give that
// form. The fixture cases seed what LuCI or a hand edit stores, such as a table name.
t.describe('property: every read meets the response-only keywords', () => {
	let schemas = json(fs.readfile("build/openapi.json")).components.schemas;
	let found = 0;
	let files = fs.lsdir('src/resources') ?? [];
	sort(files);
	for (let f in files) {
		if (!match(f, /\.uc$/)) continue;
		let mod = loadfile('src/resources/' + f)();
		let cases = filter(fx.CASES, (c) => c.file == f);
		let name = "";
		for (let w in split(replace(f, /\.uc$/, ""), /[._]/)) name += uc(substr(w, 0, 1)) + substr(w, 1);
		for (let field, spec in mod.schema_properties ?? {}) {
			if (type(spec?.["x-uapi-read"]) != "object") continue;
			found++;
			t.it(sprintf("%s %s", f, field), () => {
				t.assert_true(length(cases) > 0);
				let published = schemas[name + "Response"].properties[field];
				for (let k, v in spec["x-uapi-read"])
					t.assert_deep_equal(published[k], v, sprintf("%sResponse.%s.%s", name, field, k));
				for (let c in cases) {
					let view = mod.fromUci({ '.name': c.id, '.anonymous': false, ...c.section }, null);
					t.assert_deep_equal(handler.check_schema_types({ [field]: published }, { [field]: view[field] }), []);
				}
			});
		}
	}
	t.it('finds keywords to check', () => t.assert_true(found > 0));
});
