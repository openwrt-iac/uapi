let values = require('values');

// LuCI's hostname datatype, with the limits of a DNS name: labels of 1 to 63 characters, and 253 in all.
// No final dot: unbound's dnsmasq.sh (openwrt/packages) adds one to each name without removing the one
// that is there, and unbound does not start with the name that ends with two.
const NAME_WRITE = "^([a-zA-Z0-9_]{1,63}|[a-zA-Z0-9_]([a-zA-Z0-9_-]{0,61}|[a-zA-Z0-9_-]{0,62}(\\.[a-zA-Z0-9_-]{1,63})*\\.[a-zA-Z0-9_-]{0,62})[a-zA-Z0-9])$";

function fromUci(section) {
	return {
		id: section['.name'],
		managed: !section['.anonymous'],
		name: values.config_get(section.name) ?? null,
		ip: values.config_get(section.ip) ?? null,
		instance: values.config_get(section.instance) ?? null,
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	if (json.name != null)     out.name = json.name;
	if (json.ip != null)       out.ip = json.ip;
	if (json.instance != null) out.instance = json.instance;
	return out;
}

function validate(json, conn) {
	let errs = [];

	values.require_present(errs, json, "name");
	if (type(json.name) == "string" && length(json.name) > 253)
		push(errs, { field: "name", code: "out_of_range",
		             message: "must be at most 253 characters, the length of a DNS name, which unbound refuses past it" });
	if (values.require_present(errs, json, "ip") && !values.is_valid_ip(json.ip))
		push(errs, { field: "ip", code: "invalid_format",
		             message: "must be a valid IPv4 or IPv6 address without a prefix length" });

	// dnsmasq.init applies a domain that names an instance only to that instance, so a name
	// that matches no `config dnsmasq` section leaves the record in no hosts file.
	if (conn != null && json.instance != null && json.instance != "") {
		if (values.section_index(conn, 'dhcp', 'dnsmasq', '.name')[json.instance] == null)
			push(errs, { field: "instance", code: "conflict",
			             message: sprintf("no dhcp/dnsmasq section named %J exists", json.instance) });
	}

	return errs;
}

return {
	package: "dhcp",
	type: "domain",
	// dnsmasq.init writes each domain into the hosts file of its instance, and unbound makes A,
	// AAAA and PTR records of them when its add_extra_dns is set. odhcpd does not read them.
	reload_if_running: ["dnsmasq", "unbound"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	openapi_singular: "DHCP domain",
	openapi_required: ["name", "ip"],
	schema_properties: {
		name:     { "x-uapi-read-nullable": true, type: "string", pattern: "^[^ \t]*$", "x-uapi-pattern-message": "must be one word, with no space or tab",
		            "x-uapi-write": { pattern: NAME_WRITE, "x-uapi-pattern-message": "must be labels of 1 to 63 letters, digits, underscores and dashes, joined by dots, in a name that starts with a letter, a digit or an underscore and, if it holds a dash or a dot, ends with a letter or a digit, so it takes no final dot" },
		            description: "Hostname that dnsmasq answers with `ip`, LuCI's Hostname. A write takes letters, digits, underscores, dashes and dots, in the shape that LuCI's `hostname` datatype takes, with the limits of a DNS name, which unbound enforces: labels of 1 to 63 characters, and at most 253 characters in all. A write also refuses the final dot that LuCI takes: unbound's `dnsmasq.sh` adds a dot to the name of the record that `add_extra_dns` makes, without removing the one that is there, and unbound does not start with a name that ends with two. LuCI also refuses a name with a dot that holds only digits and dots, such as `10.0.0.1`, but a write takes it. A read also gives another single word. A stored value with a space or a tab is an error of the section and blocks every write of it: dnsmasq.init makes each word a name of the address, and unbound takes the whole value as one name. A stored list reads as its values joined with spaces, as dnsmasq.init reads it, and blocks a write the same way." },
		ip:       { "x-uapi-read-nullable": true, type: "string",
		            description: "IPv4 or IPv6 address without a prefix length, LuCI's IP address. dnsmasq skips a domain without one." },
		instance: { type: ["string", "null"], "x-uapi-clear-on-omit": true,
		            description: "The dhcp/dnsmasq section (instance) whose hosts file gets this record. Unset, every instance gets it. A write refuses a name that no dhcp/dnsmasq section has, with `422 conflict`. A stored list of two or more values reads as those values joined with spaces, as dnsmasq.init reads it, and so names no section. Such a value, or a stored name that no section has, blocks every write of the record until a write sets `instance` or clears it. unbound ignores it. LuCI's form does not show it." },
	},
};
