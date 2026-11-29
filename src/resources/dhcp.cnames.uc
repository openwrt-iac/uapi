let values = require('values');

const HOSTNAME = "^([a-zA-Z0-9_]+|[a-zA-Z0-9_][a-zA-Z0-9_.-]*[a-zA-Z0-9]\\.?)$";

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

	let has_cname = values.require_present(errs, json, "cname");
	values.require_present(errs, json, "target");

	// dnsmasq does not start with a name that has a label of more than 63 characters ("bad CNAME").
	for (let field in [ "cname", "target" ])
		if (type(json[field]) == "string" && length(filter(split(json[field], "."), (l) => length(l) > 63)) > 0)
			push(errs, { field, code: "out_of_range",
			             message: "must have no label of more than 63 characters, since dnsmasq does not start with one" });

	if (conn != null && json.instance != null && json.instance != "") {
		if (values.section_index(conn, 'dhcp', 'dnsmasq', '.name')[json.instance] == null)
			push(errs, { field: "instance", code: "conflict",
			             message: sprintf("no dhcp/dnsmasq section named %J exists", json.instance) });
	}

	// dnsmasq refuses to start on an alias that one instance gets twice ("duplicate CNAME"), and
	// filter_dnsmasq gives a section without instance to every instance. dnsmasq.init skips a section
	// without target, so its alias reaches no instance.
	if (conn != null && has_cname && type(json.cname) == "string") {
		let key = alias_key(json.cname);
		let mine = json.instance ?? "";
		let other = null;
		conn.uci_foreach('dhcp', 'cname', function(s) {
			if (s['.name'] == id || (values.config_get(s.target) ?? "") == "") return;
			let theirs = values.config_get(s.instance) ?? "";
			if (mine != "" && theirs != "" && mine != theirs) return;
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
		cname:    { "x-uapi-read-nullable": true, type: "string", pattern: "^[^ \t]*$",
		            "x-uapi-write": { pattern: HOSTNAME },
		            description: "Alias that dnsmasq answers with a CNAME to `target`, LuCI's Domain. A write takes letters, digits, underscores, dashes and dots, in the shape of LuCI's `hostname` datatype. A label of more than 63 characters is an error of the section, as in LuCI's form, because dnsmasq does not start with it. LuCI's form also takes a leading `*`, `*.` or `.`, which a write refuses: dnsmasq treats `*.` as a wildcard only in an `auth-zone`, and otherwise answers only a query for the literal name, as it does for the other two. A read gives any single word. A stored value with a space or a tab is an error of the section and blocks every write of it, because unbound splits its records at spaces. A stored list reads as its values joined with spaces, as dnsmasq.init reads it, and blocks a write the same way. An alias that another section already gives to the same dnsmasq instance answers `422 conflict`, compared without case and without a final dot, since dnsmasq does not start with it. A section without `target` gives no alias, as dnsmasq.init skips it." },
		target:   { "x-uapi-read-nullable": true, type: "string", pattern: "^[^ \t]*$",
		            "x-uapi-write": { pattern: HOSTNAME },
		            description: "Name that the alias points to, LuCI's Target. A write takes the shape of LuCI's `hostname` datatype, and a read gives any single word. A label of more than 63 characters is an error of the section, because dnsmasq does not start with it. LuCI's form takes it here. dnsmasq answers the CNAME only for a target that it knows itself, such as a `dhcp/domains` record, a static lease or another CNAME, not for one that it would ask upstream. A stored value with a space or a tab, or a list, is an error of the section as for `cname`." },
		instance: { type: ["string", "null"],
		            description: "The dhcp/dnsmasq section (instance) that answers this alias. Unset, every instance does. unbound ignores it. LuCI's form does not show it." },
	},
};
