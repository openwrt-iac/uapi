let values = require('values');
let fw_bool = values.fw_bool;
let as_list = values.as_list;

const BOOLS = [ "enabled", "counters" ];
const COMMENT_MAX = 128;
const NAME_BYTES_MAX = 255;

// fw4 prints the name without quotes, and nft 1.1 reads these words as its own there, so one set with
// such a name stops the whole ruleset.
const NFT_KEYWORDS = ". accept add ah all and arp auto-merge bridge cgroup chain comment comp constant continue counter cpu "
	+ "create ct day dccp define delete describe destroy device devices dnat drop dst dup dynamic ecn element elements "
	+ "eq esp ether exists expires export exthdr fib flags flow flowtable flush frag fwd gc-interval ge geneve goto gre "
	+ "gretap gt handle hbh hook hour ibriport ibrname icmp icmpv6 igmp iif iifgroup iifname iiftype import include "
	+ "index inet insert interval ip ip6 ipsec jhash jump le limit list ll log lt map mark masquerade meta meter mh missing "
	+ "monitor ne netdev nftrace nh not notrack numgen obriport obrname offload oif oifgroup oifname oiftype or osf "
	+ "pkttype policy priority queue quota random redefine redirect reject rename replace reset return rt rt0 rt2 "
	+ "rtclassid rule ruleset sctp secmark set size skgid skuid snat socket srh symhash synproxy table tcp th time "
	+ "timeout tproxy tunnel type typeof udp udplite undefine update vlan vmap vni vxlan xor xt";

function fromUci(section) {
	let anonymous = !!section['.anonymous'];
	return {
		id: section['.name'],
		managed: !anonymous,
		name: values.string_or_null(section.name),
		comment: values.string_or_null(section.comment),
		enabled: fw_bool(section.enabled, true),
		// Null and not "ipv4": fw4 takes both families for an unset one on a set of MACs alone.
		family: values.fw_enum_family(section.family),
		match: values.fw_set_fields(section.match),
		entry: values.as_word_list_or_null(section.entry),
		maxelem: values.fw_int(section.maxelem),
		timeout: values.fw_int(section.timeout),
		counters: fw_bool(section.counters, false),
		loadfile: values.string_or_null(section.loadfile),
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	for (let opt in [ "name", "comment", "family", "loadfile" ])
		out[opt] = (type(json[opt]) == "string" && json[opt] != "") ? json[opt] : [];
	for (let opt in BOOLS)
		out[opt] = (json[opt] != null) ? (json[opt] ? "1" : "0") : [];
	for (let opt in [ "maxelem", "timeout" ])
		out[opt] = (json[opt] != null) ? "" + json[opt] : [];
	for (let opt in [ "match", "entry" ])
		out[opt] = (type(json[opt]) == "array") ? json[opt] : [];
	return out;
}

function field_type(f) {
	return replace(f, /^.*_/, "");
}

// fw4's parse_mac: an address or a range of them, whose end is not before its start.
function mac_ok(w) {
	if (!values.whole_match(w, /^([0-9a-f]{1,2}[:-]){5}[0-9a-f]{1,2}(-([0-9a-f]{1,2}[:-]){5}[0-9a-f]{1,2})?$/i)) return false;
	let bytes = map(match(w, /[0-9a-f]+/gi), (b) => sprintf("%02x", hex(b[0])));
	return length(bytes) == 6 || join("", slice(bytes, 0, 6)) <= join("", slice(bytes, 6));
}

function is_range(w, t) {
	return (t == "mac") ? length(match(w, /[0-9a-f]+/gi)) == 12 : (t != "port" && !!match(w, /[\/-]/));
}

// Whether fw4 puts the entry in the set.
function entry_ok(entry, fields, family) {
	let words = split(entry, /[ \t]+/);
	if (length(words) != length(fields)) return false;
	for (let i, f in fields) {
		let w = words[i], t = field_type(f);
		if (t == "mac") {
			if (!mac_ok(w)) return false;
		}
		else if (t == "port") {
			if (values.port_problem(w, false) != null || match(w, /[-:]/)) return false;
		}
		else {
			if (values.address_problem(w) != null || substr(w, 0, 1) == "!") return false;
			if (values.has_noncontiguous_mask(w)) return false;
			if (match(w, /[.:]/) && (index(w, ":") >= 0) != (family == "ipv6")) return false;
		}
	}
	return true;
}

function entry_forms(fields, family) {
	let ip = ((family == "ipv6") ? "an IPv6" : "an IPv4") + " address, prefix or range";
	let forms = { ip, net: ip, mac: "a MAC address or range", port: "a port" };
	return join(", a space and ", map(fields, (f) => forms[field_type(f)]));
}

function validate(json, conn, id, delta, partial) {
	let errs = [];
	let refused = (opts, refuses, hint) =>
		values.fw_refused_options(errs, conn, id, delta, partial, opts, refuses, hint);
	values.fw_refused_bools(errs, conn, id, delta, partial, BOOLS);
	refused([ "comment", "loadfile" ], (v) => type(v) != "string", "a string or null");
	refused([ "maxelem", "timeout" ], (v) => values.fw_int(v) == null, "an integer or null");
	refused([ "family" ], (v) => values.fw_enum_family(v) == null, "any, ipv4, ipv6 or null");
	let before = length(errs);
	refused([ "match" ], (v) => length(as_list(v)) > 0 && values.fw_set_fields(v) == null, "a list of the fields that the schema names");

	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	let view = (type(stored) == "object") ? fromUci(stored) : {};
	let moved = (f) => stored == null || sprintf("%J", view[f]) != sprintf("%J", json[f]);
	let active = json.enabled !== false;

	values.require_present(errs, json, "name");
	if (type(json.name) == "string" && moved("name")
	    && (length(json.name) > NAME_BYTES_MAX || index(split(NFT_KEYWORDS, " "), json.name) >= 0))
		push(errs, { field: "name", code: "invalid_format",
		             message: sprintf("must be at most %d bytes and no keyword of nft, such as set or ip: fw4 would apply no ruleset", NAME_BYTES_MAX) });
	if (type(json.comment) == "string" && length(json.comment) > COMMENT_MAX && (active || moved("comment")))
		push(errs, { field: "comment", code: "out_of_range",
		             message: sprintf("must be at most %d bytes, the limit of nft: fw4 would apply no ruleset", COMMENT_MAX) });

	let fields = as_list(json.match), known = [];
	if (length(fields) == 0) {
		if (length(errs) == before)
			push(errs, { field: "match", code: "required", message: "is required, because fw4 skips a set without a field to match" });
		return errs;
	}
	for (let i, f in fields) {
		if (type(f) != "string") return errs;
		if (index(values.SET_FIELDS, f) < 0)
			push(errs, { field: sprintf("match[%d]", i), code: "not_in_enum",
			             message: sprintf("must be one of %s: fw4 skips the set otherwise", join(", ", values.SET_FIELDS)) });
		else push(known, f);
	}
	if (length(known) < length(fields)) return errs;

	let has_net = length(filter(fields, (f) => field_type(f) == "net")) > 0;
	if (json.family == "any" && (has_net || length(filter(fields, (f) => field_type(f) == "ip")) > 0))
		push(errs, { field: "family", code: "conflict",
		             message: "must be ipv4 or ipv6 when `match` holds an ip or a net, because fw4 skips the set otherwise" });

	// fw4 leaves out an entry that it cannot read and keeps the set, so a stored one blocks no write.
	let old = (moved("match") || moved("family")) ? [] : as_list(view.entry);
	let entries = as_list(json.entry), distinct = {};
	for (let i, e in entries) {
		if (type(e) != "string") continue;
		distinct[lc(e)] = true;
		if (index(old, e) < 0 && !entry_ok(e, fields, json.family))
			push(errs, { field: sprintf("entry[%d]", i), code: "invalid_format",
			             message: sprintf("must be %s, as `match` and `family` say: fw4 would not put this entry in the set", entry_forms(fields, json.family)) });
	}
	// An entry counts as one element, also a prefix or a range. nft merges adjacent ones in a set of one
	// field, so a stored set of them can load with more entries than maxelem, and blocks no other write.
	let ranged = has_net || length(filter(entries, (e) => type(e) == "string"
		&& length(filter(split(e, /[ \t]+/), (w, n) => is_range(w, field_type(fields[n] ?? "port")))) > 0)) > 0;
	if (json.maxelem > 0 && length(distinct) > json.maxelem
	    && (moved("maxelem") || moved("entry") || (active && (!ranged || view.enabled === false))))
		push(errs, { field: "maxelem", code: "conflict",
		             message: "is less than the number of entries, so nft would refuse the whole ruleset" });

	return errs;
}

return {
	package: "firewall",
	type: "ipset",
	reload: ["firewall"],
	unique_field: "name",
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	openapi_singular: "firewall ipset",
	openapi_required: ["name", "match"],
	schema_properties: {
		name:     { type: ["string", "null"], "x-uapi-write": { pattern: "^[a-zA-Z_.][a-zA-Z0-9/_.-]*$" },
		            description: "Name of the nftables set, by which `match.ipset` of firewall/rules and firewall/redirects refers to it. A keyword of nft, such as set or ip, is refused, because fw4 would then apply no ruleset. A rename or a delete does not change the rules that name the set, and fw4 skips each of them until it names a set that exists." },
		comment:  { type: ["string", "null"], "x-uapi-write": { maxLength: COMMENT_MAX },
		            description: sprintf("Comment of the set, of at most %d bytes.", COMMENT_MAX) },
		enabled:  { "x-uapi-read-nullable": true, type: "boolean", default: true,
		            description: "fw4 leaves out a disabled set, and skips each rule that names it. " + values.FW_BOOL_REFUSED },
		family:   { type: ["string", "null"], enum: [ "any", "ipv4", "ipv6", null ],
		            description: "Address family of the set. Unset, fw4 takes ipv4, and both families for a set of `mac` alone. `any` needs a set without ip and net." },
		match:    { "x-uapi-read-nullable": true, type: "array", items: { type: "string", enum: values.SET_FIELDS },
		            description: "The packet fields that an entry holds, in order: ip or net for an address, port for a port, mac for a MAC address. A prefix says the direction, src_ or dest_, and dst_ is the same as dest_. Without one it is the source. A rule can match only the source of a mac. At least one is required. A stored value that fw4 refuses reads null and is an error of the section, because fw4 then skips the set." },
		entry:    { type: ["array", "null"], items: { type: "string" },
		            description: "The entries, each with one value for each field of `match`, with a space between them, such as `192.0.2.1 443` for dest_ip and dest_port. An address is a single one, a prefix, a range such as `192.0.2.1-192.0.2.9`, or the name of a network interface, and a MAC address can be a range too. firewall4 before 2026-12-29 takes no range, and no prefix in an ip field. A write refuses a new entry that fw4 would leave out of the set. fw4 also leaves out a prefix or a range in a set of ip or mac that a rule of an nftables include fills, and one that crosses another in a set of several fields." },
		maxelem:  { type: ["integer", "null"], "x-uapi-write": { minimum: 0, maximum: 4294967295 },
		            description: "Most elements that the set holds. Unset or 0 sets no limit, and nft takes no number above 4294967295. nft refuses the whole ruleset when the entries and `loadfile` hold more. A write refuses a number below that of the entries, where each prefix and each range counts as one, also when nft would merge them. uapi does not count the lines of `loadfile`, so leave room for them." },
		timeout:  { type: ["integer", "null"], "x-uapi-write": { minimum: 0, maximum: 4294967 },
		            description: "Seconds until nftables removes an element, also one of `entry` and `loadfile`, which come back with the next reload of the firewall. 0 keeps the elements, and lets a rule add one with its own timeout. Unset, elements do not expire." },
		counters: { "x-uapi-read-nullable": true, type: "boolean", default: false,
		            description: "Count the packets and bytes of each element. " + values.FW_BOOL_REFUSED },
		loadfile: { type: ["string", "null"], "x-uapi-write": { pattern: "^/" },
		            description: "Absolute path of a file with more entries, one on each line, which fw4 reads as root at each start and reload. It skips an empty line, one that starts with #, and one that is no entry of the set. A missing file is no error. LuCI uploads such files to /etc/luci-uploads. uapi does not read the file, and does not check its lines." },
	},
};
