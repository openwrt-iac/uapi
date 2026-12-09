let values = require('values');

// A write takes no final dot: unbound's dnsmasq.sh (openwrt/packages) adds one to each name without
// removing the one that is there, and unbound does not start with the name that ends with two.
// LuCI's CNAME form checks cname with its own validateHostname, whose labels are stricter than the
// hostname datatype that it uses for target.
const LABEL = "[a-zA-Z0-9_]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?";
const CNAME_WRITE = "^" + LABEL + "(\\." + LABEL + ")*$";
// LuCI's hostname datatype: a name with a dot must also hold a character other than a digit or a
// dot.
const TARGET_WRITE = "^([a-zA-Z0-9_]+|[a-zA-Z_][a-zA-Z0-9_.-]*[a-zA-Z0-9]"
	+ "|[a-zA-Z0-9_][a-zA-Z0-9_.-]*[a-zA-Z_-][a-zA-Z0-9_.-]*[a-zA-Z0-9]|[a-zA-Z0-9_][a-zA-Z0-9_.-]*[a-zA-Z])$";

const ONE_WORD = "must be one word, with no space or tab";

function fromUci(section) {
	return {
		id: section['.name'],
		managed: !section['.anonymous'],
		cname: values.config_get(section.cname) ?? null,
		target: values.config_get(section.target) ?? null,
		instance: values.config_get(section.instance) ?? null,
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	if (json.cname != null)    out.cname = json.cname;
	if (json.target != null)   out.target = json.target;
	if (json.instance != null) out.instance = json.instance;
	return out;
}

// dnsmasq compares aliases as hostname_isequal does: without case and without the final dot.
function alias_key(v) {
	return rtrim(lc(v), ".");
}

function validate(json, conn, id) {
	let errs = [];

	let has_cname = values.require_present(errs, json, "cname") && type(json.cname) == "string";
	let has_target = values.require_present(errs, json, "target") && type(json.target) == "string";

	// dnsmasq does not start with a name of more than 253 characters without its final dot, or with a
	// label of more than 63 ("bad CNAME"), or with an alias that points to itself ("CNAME loop").
	for (let field in [ "cname", "target" ])
		if (type(json[field]) == "string" && (length(replace(json[field], /\.$/, "")) > 253
		    || length(filter(split(json[field], "."), (l) => length(l) > 63)) > 0))
			push(errs, { field, code: "out_of_range",
			             message: "must have at most 253 characters without a final dot, and no label of more than 63, since dnsmasq does not start with a longer name" });
	if (has_cname && has_target && alias_key(json.cname) == alias_key(json.target))
		push(errs, { field: "target", code: "conflict",
		             message: "must differ from cname, since dnsmasq does not start with an alias that points to itself" });

	let instances = (conn != null) ? values.section_index(conn, 'dhcp', 'dnsmasq', '.name') : {};
	let mine = json.instance ?? "";
	if (conn != null && mine != "" && instances[mine] == null)
		push(errs, { field: "instance", code: "conflict",
		             message: sprintf("no dhcp/dnsmasq section named %J exists", json.instance) });

	// dnsmasq does not start with an alias that one instance gets twice ("duplicate CNAME").
	// filter_dnsmasq gives a section without instance to every instance, and one whose instance names
	// no dnsmasq section to none. dnsmasq.init skips a section without target.
	if (conn != null && has_cname && has_target && (mine == "" || instances[mine] != null)) {
		let key = alias_key(json.cname);
		let other = null;
		conn.uci_foreach('dhcp', 'cname', function(s) {
			let theirs = values.config_get(s.instance) ?? "";
			if (s['.name'] == id || (values.config_get(s.target) ?? "") == ""
			    || (theirs != "" && (instances[theirs] == null || (mine != "" && mine != theirs))))
				return;
			if (alias_key(values.config_get(s.cname) ?? "") == key) {
				other = s['.name'];
				return false;
			}
		});
		if (other != null)
			push(errs, { field: "cname", code: "conflict",
			             message: sprintf("section 'dhcp.%s' already gives the alias %J to the same dnsmasq instance", other, json.cname) });
	}

	return errs;
}

return {
	package: "dhcp",
	type: "cname",
	// dnsmasq.init passes each cname to its instances as --cname, and unbound makes a CNAME record
	// of it when its add_extra_dns is 3. odhcpd does not read them.
	reload_if_running: ["dnsmasq", "unbound"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	openapi_singular: "DHCP CNAME",
	openapi_required: ["cname", "target"],
	schema_properties: {
		cname:    { "x-uapi-read-nullable": true, type: "string", pattern: "^[^ \t]*$", "x-uapi-pattern-message": ONE_WORD,
		            "x-uapi-write": { pattern: CNAME_WRITE, "x-uapi-pattern-message": "must be labels of 1 to 63 letters, digits and dashes, joined by dots, each label starting with a letter, a digit or an underscore and, if it has two characters or more, ending with a letter or a digit, with no wildcard and no final dot" },
		            description: "Alias that dnsmasq answers with a CNAME to `target`, LuCI's Domain. A write takes the labels that LuCI's form takes: letters, digits and dashes, at most 63 characters, starting with a letter, a digit or an underscore and, with two characters or more, ending with a letter or a digit. LuCI's form also takes a leading `*`, `*.` or `.`, which a write refuses: dnsmasq treats `*.` as a wildcard only in an `auth-zone`, and otherwise answers only a query for the literal name, as it does for the other two. A write also refuses a final dot, which LuCI's form takes: unbound's `dnsmasq.sh` adds a dot when it makes its record of the alias, without removing the one that is there, and unbound does not start with a name that ends with two. dnsmasq reads the name the same way without it. A read gives any single word. A name of more than 253 characters without its final dot, or with a label of more than 63, is an error of the section, because dnsmasq does not start with it. A stored value with a space or a tab is an error of the section and blocks every write of it, because unbound splits its records at spaces. A stored list reads as its values joined with spaces, as dnsmasq.init reads it, and blocks a write the same way. An alias that another section already gives to the same dnsmasq instance answers `422 conflict`, compared without case and without a final dot, since dnsmasq does not start with it. A section without `target`, or whose `instance` names no dnsmasq section, gives no alias, as dnsmasq.init skips it." },
		target:   { "x-uapi-read-nullable": true, type: "string", pattern: "^[^ \t]*$", "x-uapi-pattern-message": ONE_WORD,
		            "x-uapi-write": { pattern: TARGET_WRITE, "x-uapi-pattern-message": "must be a name of letters, digits, underscores, dashes and dots that starts with a letter, a digit or an underscore and, if it holds a dash or a dot, ends with a letter or a digit, so it takes no final dot, and a name with a dot must also hold a letter, an underscore or a dash" },
		            description: "Name that the alias points to, LuCI's Target. A write takes the shape of LuCI's `hostname` datatype: letters, digits, underscores, dashes and dots, and a name with a dot also holds a character other than a digit or a dot, so `10.0.0.1` is refused. A write also refuses a final dot, as for `cname`. A read gives any single word. A name of more than 253 characters without its final dot, or with a label of more than 63, is an error of the section, because dnsmasq does not start with it. LuCI's form takes such a label here. A target equal to `cname`, compared as for a duplicate alias, answers `422 conflict`, because dnsmasq does not start with an alias that points to itself. A loop through other sections is left to the `--test` check of dnsmasq. dnsmasq answers the CNAME only for a target that it knows itself, such as a `dhcp/domains` record, a static lease or another CNAME, not for one that it would ask upstream. A stored value with a space or a tab, or a list, is an error of the section as for `cname`." },
		instance: { type: ["string", "null"], "x-uapi-clear-on-omit": true,
		            description: "The dhcp/dnsmasq section (instance) that answers this alias. Unset, every instance does. A write refuses a name that no dhcp/dnsmasq section has, with `422 conflict`. A stored list of two or more values reads as those values joined with spaces, as dnsmasq.init reads it, and so names no section. Such a value, or a stored name that no section has, blocks every write of the record until a write sets `instance` or clears it. unbound ignores it. LuCI's form does not show it." },
	},
};
