#!/usr/bin/ucode

// Walks src/resources/*.uc and fails CI on four drift conditions in
// schema_properties annotations vs fromUci and the docs:
//
//   1. fromUci has an unconditional default for a field, but schema_properties
//      either lacks the field entirely OR has the field without `default: V`
//      matching the fromUci fallback. The terraform-provider-uapi reads
//      `default:` to keep the field Optional+Computed (sticky); a missing
//      annotation makes the provider treat the field as caller-owned, which
//      causes perpetual non-converging diffs on apply.
//
//   2. A field carries both `default: V` and `"x-uapi-clear-on-omit": true`.
//      The two are mutually exclusive: a defaulted field cannot be safely
//      cleared (apply clears uci, fromUci re-defaults, next plan diffs again).
//
//   3. Conditional defaults: a `fromUci` field defaulted inside an
//      `if (proto == ...)` block (assigned via `view.X = ...`) or wrapped in
//      a `(section.X != null) ? ... : null` ternary has no static literal
//      value, so it must NOT carry `default:` in schema_properties. The lint
//      anchors detection on dict-literal assignments (`<jsonkey>: <expr>`),
//      which naturally excludes both `view.X = ...` and the ternary form
//      (because the ternary's left-hand expression starts with `(` not
//      `normalize_bool`).
//
//   4. A resource with a flagged field is missing from the set that docs/adding-a-resource.md
//      lists, or its row in docs/resources.md does not name the flag. Or the reverse: the set or a
//      row names a resource without a flagged field.
//
// Patterns detected (in fromUci's returned dict literal):
//   - <jsonkey>: <normalize_bool|platform_bool|shell_bool|fw_bool>(section.<ucikey>, true|false)
//   - <jsonkey>: <same>(section["<ucikey>"], true|false)
//   - <jsonkey>: strict_bool(section.<ucikey>)   -- default false
//   - <jsonkey>: section.<ucikey> ?? "literal"   -- or || "literal", for an empty value too,
//     and either with section.<ucikey> inside values.config_get()
//
// Captures the JSON-side key (the schema property name), not the uci-side
// key. Some resources name them differently (e.g. dropbear's password_auth
// JSON key maps to uci's PascalCase PasswordAuth option).
//
// Patterns NOT detected (silently skipped; authors of new code must remember
// to annotate manually):
//   - out[<dynvar>] = normalize_bool(...)   -- dynamic key (collector loop)
//   - <jsonkey>: section.<ucikey> ?? <numeric|bool>   -- non-string ?? defaults
//   - Multi-line normalize_bool across line breaks

import * as fs from 'fs';

// A field whose default the patterns above see but which is conditional all the same, because
// the module hides it outside some protos. docs/adding-a-resource.md leaves such a default
// un-annotated: a client that filled it in would send `false` where the field is refused.
const ALLOWLIST = {
	"network.interfaces.uc:nohostroute": "wireguard and openvpn only",
	"network.interfaces.uc:client": "openvpn only",
	"network.interfaces.uc:nobind": "openvpn only",
	"network.interfaces.uc:float": "openvpn only",
	"network.interfaces.uc:client_to_client": "openvpn only",
	"network.interfaces.uc:duplicate_cn": "openvpn only",
	"network.interfaces.uc:persist_key": "openvpn only",
	"network.interfaces.uc:persist_tun": "openvpn only",
	"network.interfaces.uc:tls_server": "openvpn only",
	"network.interfaces.uc:tls_client": "openvpn only",
};

function read_file(path) {
	let f = fs.open(path, "r");
	if (!f) return "";
	let raw = f.read("all") ?? "";
	f.close();
	return raw;
}

function basename(path) {
	let parts = split(path, "/");
	return parts[length(parts) - 1];
}

function escape_regex(s) {
	let out = "";
	for (let i = 0; i < length(s); i++) {
		let c = substr(s, i, 1);
		if (c == "." || c == "(" || c == ")" || c == "[" || c == "]")
			out += "\\" + c;
		else
			out += c;
	}
	return out;
}

function find_fromuci_defaults(content) {
	let defaults = {};
	// Anchor on the dict-literal assignment shape inside fromUci. This
	// captures the JSON-side key (the schema property name) and naturally
	// excludes conditional `view.X = ...` blocks (different LHS shape) and
	// `(section.X != null) ? ... : null` ternaries (RHS starts with `(`).
	// Every helper that takes a default, not just normalize_bool. Anchoring on one name
	// meant that reclassifying 50 fields onto shell_bool silently dropped them from this
	// gate: it went from seeing 75 fields to 25 while still reporting OK. strict_bool takes no
	// default argument, but it reads an absent option as false all the same.
	let bool_dot_re     = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*(normalize_bool|platform_bool|shell_bool|fw_bool)\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*,\\s*(true|false)\\)');
	let strict_re       = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*strict_bool\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*\\)');
	let bool_bracket_re = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*(normalize_bool|platform_bool|shell_bool|fw_bool)\\(section\\["[a-zA-Z_][a-zA-Z0-9_]*"\\],\\s*(true|false)\\)');
	let str_re          = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*(values\\.config_get\\()?section\\.[a-zA-Z_][a-zA-Z0-9_]*\\)?\\s*(\\?\\?|\\|\\|)\\s*"([^"]+)"');

	for (let line in split(content, "\n")) {
		let m;
		if (m = match(line, bool_dot_re))     defaults[m[1]] = m[3];
		if (m = match(line, bool_bracket_re)) defaults[m[1]] = m[3];
		if (m = match(line, strict_re))       defaults[m[1]] = "false";
		if (m = match(line, str_re))          defaults[m[1]] = sprintf('"%s"', m[4]);
	}
	return defaults;
}

function check_schema_default(content, field, expected) {
	let in_sp = regexp(sprintf('\\b%s:[^a-zA-Z_]*\\{', field));
	if (!match(content, in_sp)) return "missing-from-schema";
	// A property body may hold one nested object, such as its x-uapi-write keywords.
	let default_re = regexp(sprintf('\\b%s:[^{}]*\\{([^{}]|\\{[^{}]*\\})*default:\\s*%s', field, escape_regex(expected)));
	if (!match(content, default_re)) return "missing-default";
	return null;
}

function check_mutex(content) {
	// A field cannot carry both default: and "x-uapi-clear-on-omit": true.
	// Two orderings to cover; both match the same dict entry by avoiding {}.
	let a = regexp('\\{([^{}]|\\{[^{}]*\\})*"x-uapi-clear-on-omit":\\s*true([^{}]|\\{[^{}]*\\})*default:');
	let b = regexp('\\{([^{}]|\\{[^{}]*\\})*default:([^{}]|\\{[^{}]*\\})*"x-uapi-clear-on-omit":\\s*true');
	return !!(match(content, a) || match(content, b));
}

// Returns the list of field names carrying "x-uapi-clear-on-omit": true. The
// codebase format puts the field-name `<f>: {` and the flag on the same line;
// a future reformatter that splits the opening brace onto its own line would
// silently bypass this scan. Assumption documented in the resource module
// style; if it breaks, fix the resource file rather than complicate the lint.
function find_clear_on_omit_fields(content) {
	let fields = [];
	let entry_re = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*\\{');
	for (let line in split(content, "\n")) {
		if (index(line, '"x-uapi-clear-on-omit": true') < 0) continue;
		let m = match(line, entry_re);
		if (m) push(fields, m[1]);
	}
	return fields;
}

// The Terraform plugin-framework rejects an apply with "Provider produced
// inconsistent result after apply" when a plain Optional attribute (which
// clear-on-omit-enabled fields must be on the provider side) reads back any
// value for an absent uci option other than null. as_list (returns []), derived
// expressions, ternaries, and `?? <non-null>` all break the contract.
function check_clear_on_omit_shape(content, fields) {
	let errors = [];
	for (let field in fields) {
		// These shapes read back null for an absent key, which is what a plain-Optional
		// attribute requires: fw_enum returns a value that is not a string as it is, and the
		// netifd readers return null for anything but a string, and as_int for anything but an integer. `as_list` is still excluded: it
		// returns `[]`, which is the inconsistent-result trap this rule exists for. config_get
		// returns an absent key as it is, and joins a list as the init scripts read it.
		let scalar_re = regexp(sprintf('\\b%s:\\s*(values\\.config_get\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*\\)|section\\.[a-zA-Z_][a-zA-Z0-9_]*)\\s*\\?\\?\\s*null', field));
		let list_re = regexp(sprintf('\\b%s:\\s*as_(word_)?list_or_null\\(', field));
		let enum_re = regexp(sprintf('\\b%s:\\s*values\\.fw_enum\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*,', field));
		let netifd_re = regexp(sprintf('\\b%s:\\s*(values\\.)?(netifd_int|netifd_string|as_int)\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*\\)', field));
		// wireless/interfaces: joined() and ucode_int() without a fallback, and a ternary that tests the key.
		let wifi_re = regexp(sprintf('\\b%s:\\s*((joined|ucode_int)\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*\\),|\\(section\\.[a-zA-Z_][a-zA-Z0-9_]* == null\\) \\? null :)', field));
		let text_re = regexp(sprintf('\\b%s:\\s*values\\.string_or_null\\(section\\.[a-zA-Z_][a-zA-Z0-9_]*\\)', field));
		if (!match(content, scalar_re) && !match(content, list_re) && !match(content, enum_re) && !match(content, netifd_re)
		    && !match(content, wifi_re) && !match(content, text_re))
			push(errors, sprintf("field '%s' has \"x-uapi-clear-on-omit\": true but its fromUci is not `section.X ?? null`, `values.config_get(section.X) ?? null`, `as_list_or_null(...)`, `as_word_list_or_null(...)`, `values.fw_enum(section.X, ...)`, `netifd_int(section.X)`, `netifd_string(section.X)`, `as_int(section.X)`, `values.string_or_null(section.X)`, `joined(section.X)`, `ucode_int(section.X)` or `(section.X == null) ? null : ...`, and each of those reads absent as null, which is what a plain-Optional attribute needs. Plain `as_list` returns [] and trips 'Provider produced inconsistent result'", field));
	}
	return errors;
}

// A clearable field must type-allow null. Provider sends explicit JSON null
// to clear; if the schema type is `"string"` (non-nullable), the wire payload
// fails the spec itself. x-uapi-read-nullable adds null to the type and the enum
// in both halves of the spec.
function check_clear_on_omit_type(content, fields) {
	let errors = [];
	let want = {};
	for (let f in fields) want[f] = true;
	let entry_open_re = regexp('([a-zA-Z_][a-zA-Z0-9_]*):\\s*\\{');
	for (let line in split(content, "\n")) {
		if (index(line, '"x-uapi-clear-on-omit": true') < 0) continue;
		let m = match(line, entry_open_re);
		if (!m || !want[m[1]]) continue;
		let has_null_in_list = !!match(line, regexp('type:\\s*\\[[^]]*"null"[^]]*\\]'));
		let is_null_scalar   = !!match(line, regexp('type:\\s*"null"'));
		let read_nullable    = index(line, '"x-uapi-read-nullable": true') >= 0;
		if (!has_null_in_list && !is_null_scalar && !read_nullable)
			push(errors, sprintf("field '%s' has \"x-uapi-clear-on-omit\": true but its type does not include \"null\" (provider sends JSON null to clear; non-nullable type rejects the wire payload)", m[1]));
	}
	return errors;
}

// The scans above read one file as text, so they miss a flag in a schema that a helper of
// src/lib/values.uc builds, such as `limit` and the schedule in `match`. This check reads the loaded
// module, whose flagged fields must read null for a section without options.
function check_loaded(path) {
	let resource = loadfile("./" + path, { raw_mode: true })();
	let errors = [], count = 0;
	let walk;
	walk = function(props, read, at) {
		for (let name, p in props) {
			if (type(p.properties) == "object") walk(p.properties, read?.[name], at + name + ".");
			if (p["x-uapi-clear-on-omit"] !== true) continue;
			count++;
			if (exists(p, "default"))
				push(errors, sprintf("field '%s%s' carries both a default and \"x-uapi-clear-on-omit\"", at, name));
			// network/interfaces shows its openvpn options only with that proto.
			if (path != "src/resources/network.interfaces.uc" && !exists(read ?? {}, name))
				push(errors, sprintf("field '%s%s' carries \"x-uapi-clear-on-omit\" but a read does not hold it", at, name));
			if (read?.[name] != null)
				push(errors, sprintf("field '%s%s' carries \"x-uapi-clear-on-omit\" but reads %J for a section without options, and a plain-Optional attribute needs null", at, name, read[name]));
			if (index(type(p.type) == "array" ? p.type : [ p.type ], "null") < 0 && !p["x-uapi-read-nullable"])
				push(errors, sprintf("field '%s%s' carries \"x-uapi-clear-on-omit\" but takes no null", at, name));
		}
	};
	walk(resource.schema_properties, resource.fromUci({ '.name': 'x', '.type': resource.type }, null), "");
	return { errors, count };
}

function lint_file(path, content) {
	let base = basename(path);
	let defaults = find_fromuci_defaults(content);
	let errors = [];

	for (let field in defaults) {
		let key = base + ":" + field;
		if (ALLOWLIST[key]) continue;
		let expected = defaults[field];
		let problem = check_schema_default(content, field, expected);
		if (problem == "missing-from-schema") {
			push(errors, sprintf("  %s: field '%s' has fromUci default %s but is absent from schema_properties (annotate it, or add to ALLOWLIST if the field is intentionally response-only)",
				base, field, expected));
		} else if (problem == "missing-default") {
			push(errors, sprintf("  %s: field '%s' has fromUci default %s but schema_properties.%s missing 'default: %s'",
				base, field, expected, field, expected));
		}
	}

	if (check_mutex(content))
		push(errors, sprintf("  %s: a schema_properties entry carries both 'default:' and '\"x-uapi-clear-on-omit\": true'; they are mutually exclusive (a defaulted field cannot be safely cleared without producing perpetual non-converging diffs)",
			base));

	let coo_fields = find_clear_on_omit_fields(content);
	for (let e in check_clear_on_omit_shape(content, coo_fields))
		push(errors, sprintf("  %s: %s", base, e));
	for (let e in check_clear_on_omit_type(content, coo_fields))
		push(errors, sprintf("  %s: %s", base, e));

	return errors;
}

// A client author reads in these two docs which fields a client can leave out to clear them. Both
// fell behind the code: the set missed sqm/queues, and the rows of network/interfaces, sqm/queues
// and the dhcp records did not name the flag. The check is per resource, because the row of
// network/interfaces sums up its openvpn options instead of naming each. A row counts when it says
// that fields carry the flag, so that it can still name the flag in passing. A singleton such as
// `system` has a path without a slash, so only the paths of real resources count.
function check_flag_docs(paths, flagged) {
	let errors = [];
	let has = {}, known = {};
	for (let p in flagged) has[p] = true;
	for (let p in paths) known[p] = true;
	let guide = read_file("docs/adding-a-resource.md");
	let at = index(guide, "The set today is");
	if (at < 0)
		return [ "  docs/adding-a-resource.md: no sentence starts with \"The set today is\" to list the resources whose fields carry \"x-uapi-clear-on-omit\"" ];
	let named = {};
	for (let m in match(split(substr(guide, at), /\.\s/)[0], /`([a-z0-9_\/-]+)`/g))
		if (known[m[1]]) named[m[1]] = true;
	for (let p in flagged)
		if (!named[p])
			push(errors, sprintf("  docs/adding-a-resource.md: the set of flagged fields does not name `%s`, whose fields carry \"x-uapi-clear-on-omit\"", p));
	for (let p in keys(named))
		if (!has[p])
			push(errors, sprintf("  docs/adding-a-resource.md: the set of flagged fields names `%s`, whose fields carry no \"x-uapi-clear-on-omit\"", p));
	let rows = {};
	for (let line in split(read_file("docs/resources.md"), "\n")) {
		let m = match(line, /^\| `([a-z0-9_\/-]+)`/);
		if (m && known[m[1]]) rows[m[1]] = !!match(line, /carr(y|ies) `x-uapi-clear-on-omit`/);
	}
	for (let p in flagged)
		if (!(p in rows))
			push(errors, sprintf("  docs/resources.md: no row starts with `%s`, whose fields carry \"x-uapi-clear-on-omit\"", p));
		else if (!rows[p])
			push(errors, sprintf("  docs/resources.md: the row of `%s` does not say which of its fields carry `x-uapi-clear-on-omit`", p));
	for (let p, says in rows)
		if (says && !has[p])
			push(errors, sprintf("  docs/resources.md: the row of `%s` says that a field carries `x-uapi-clear-on-omit`, but none does", p));
	return errors;
}

let resources = fs.lsdir("src/resources") ?? [];
let all_errors = [];
let paths = [], flagged = [];
let count = 0;
for (let fname in sort(resources)) {
	if (substr(fname, length(fname) - 3) != ".uc") continue;
	count++;
	let content = read_file("src/resources/" + fname);
	for (let e in lint_file("src/resources/" + fname, content)) push(all_errors, e);
	let path = replace(substr(fname, 0, length(fname) - 3), ".", "/");
	push(paths, path);
	if (index(content, "schema_properties") < 0 || index(content, "fromUci") < 0) continue;
	let loaded = check_loaded("src/resources/" + fname);
	for (let e in loaded.errors) push(all_errors, sprintf("  %s: %s", fname, e));
	if (loaded.count > 0) push(flagged, path);
}
for (let e in check_flag_docs(paths, flagged)) push(all_errors, e);

if (length(all_errors) > 0) {
	printf("FAIL: schema_properties annotations drift:\n");
	for (let e in all_errors) printf("%s\n", e);
	printf("\nFix the resource module or the doc. Only a fromUci default can be excused, in tests/lint_defaults.uc::ALLOWLIST.\n");
	exit(1);
}

printf("OK: %d resources checked, schema_properties annotations consistent, and the docs name the %d with flagged fields\n", count, length(flagged));
