let values = require('values');
let platform_bool = values.platform_bool;
let ucode_int = values.ucode_int;

const VALID_MODES = {
	"ap": true, "sta": true, "adhoc": true, "wds": true, "monitor": true, "mesh": true, "ahdemo": true,
};
// wifi-scripts sets up no interface in mode wds, and LuCI writes a WDS access point or station as
// mode ap or sta with option wds, so only a read takes wds. LuCI also writes ahdemo, which
// wifi-scripts skips as it skips a section without a mode.
const WRITE_MODES = filter(keys(VALID_MODES), (m) => !(m in [ "wds", "ahdemo" ]));
// In these modes mac80211.sh can pass the SSID to wdev.uc inside a single-quoted shell
// argument, and the JSON encoding leaves a single quote as it is.
const SHELL_SSID_MODES = { "monitor": true, "adhoc": true, "mesh": true };
const VALID_ENCRYPTION = {
	"none": true, "wep": true, "owe": true,
	"psk": true, "psk2": true, "psk-mixed": true,
	"sae": true, "sae-mixed": true,
	"wpa": true, "wpa2": true, "wpa3": true, "wpa3-mixed": true,
	"sae-compat": true, "wpa3-192": true, "psk3": true, "psk3-mixed": true, "wpa-mixed": true,
	// LuCI writes these, and the shell wifi-scripts read the open or shared WEP authentication.
	"wep-open": true, "wep-shared": true,
};
// LuCI appends a forced cipher, as in psk2+ccmp, to these modes of the enum, and
// parse_encryption in wifi-scripts also reads the older aes spellings.
const CIPHER_MODES = [ "psk", "psk2", "psk-mixed", "sae", "wpa", "wpa2", "wpa-mixed", "wpa3", "wpa3-mixed", "wpa3-192" ];
const CIPHERS = [ "ccmp", "ccmp256", "gcmp", "gcmp256", "tkip", "tkip+ccmp",
                  "aes", "tkip+aes", "aes+tkip", "ccmp+tkip" ];
for (let m in CIPHER_MODES)
	for (let c in CIPHERS)
		VALID_ENCRYPTION[m + "+" + c] = true;
// Encryption modes that take no passphrase. owe (Opportunistic Wireless
// Encryption) is keyless and is the stock default on 6 GHz radios.
const NO_KEY_ENCRYPTION = { "none": true, "wep": true, "wep-open": true, "wep-shared": true, "owe": true };
const KEY_ENCRYPTION = filter(keys(VALID_ENCRYPTION), (e) => !NO_KEY_ENCRYPTION[e]);
// wifi-scripts copies key, nasid, the 802.11r options and the key holder lists into the daemon's
// config without escaping, so a newline in one of them starts a directive of the writer's choice.
// A token scoped to wireless interfaces set a key that ended in `\nssid2="x"`, and hostapd
// broadcast x while every read still showed the old SSID.
const ONE_LINE = "must not contain a newline: wifi-scripts writes it into the daemon's config as one line";
// hostapd reads its config 4096 bytes at a time and takes the rest of a longer line as a line of
// its own, which is the same injection without a newline.
const LINE_MAX = 1024;
const TOO_LONG = sprintf("must be at most %d bytes: wifi-scripts writes it as one line of hostapd's config, and hostapd starts a new line after 4095 bytes", LINE_MAX);

// hostapd refuses its whole config for one key holder entry that it cannot parse, and takes any
// entry that it can. wifi-scripts turns the first two commas into the spaces that add_r0kh() and
// add_r1kh() split on, and leaves an entry already in hostapd's own form, with spaces, as it is.
// hwaddr_aton() reads a MAC address and ignores what follows it, add_r0kh() takes an R0KH-ID of at
// most 47 bytes, and rkh_derive_key() reads 64 hex digits, or 32 in the older form, and ignores
// the rest.
const RKH_MAC = values.MAC_PATTERN + "[^ ,]*";
const R0KH_PATTERN = "^" + RKH_MAC + "[ ,][^ ,]{0,47}[ ,][0-9A-Fa-f]{32}";
const R1KH_PATTERN = "^" + RKH_MAC + "[ ,]" + RKH_MAC + "[ ,][0-9A-Fa-f]{32}";
const KEY_HOLDERS = {
	r0kh: { re: regexp(R0KH_PATTERN),
	        message: "must be <MAC>,<R0KH-ID>,<key> as hostapd reads it: a MAC address with colons, an R0KH-ID of at most 47 bytes with no space or comma, and a key that starts with 32 or 64 hex digits" },
	r1kh: { re: regexp(R1KH_PATTERN),
	        message: "must be <MAC>,<R1KH-ID>,<key> as hostapd reads it: two MAC addresses with colons, and a key that starts with 32 or 64 hex digits" },
};
// hostapd refuses a NAS identifier longer than 48 bytes when it runs a fast transition key
// management.
const NASID_MAX = 48;
// RADIUS_MAX_ATTR_LEN: hostapd cannot add a longer NAS-Identifier to a RADIUS message.
const RADIUS_NASID_MAX = 253;
const SSID_MAX = 32;
const MD_PATTERN = "^[0-9A-Fa-f]{4}$";
const MD_RE = regexp(MD_PATTERN);
const R1KH_ID_PATTERN = "^[0-9A-Fa-f]{12}$";
const R1KH_ID_RE = regexp(R1KH_ID_PATTERN);

// The modes whose key wifi-scripts writes as a line: a passphrase or a PSK for hostapd, or a psk or
// sae_password for wpa_supplicant.
const KEY_LINE_MODES = { "psk": true, "psk2": true, "psk-mixed": true, "sae": true, "sae-mixed": true, "sae-compat": true };
// The modes whose key supplicant.uc writes as psk in mode sta and adhoc. Plain sae gets sae_password,
// which wpa_supplicant takes at any length.
const STA_PSK_MODES = { "psk": true, "psk2": true, "psk-mixed": true, "sae-mixed": true };
// supplicant.uc puts the key between double quotes as it is, and wpa_supplicant ends a config line at a
// `#` outside a quoted string.
const STA_COMMENT_RE = /^[^"]*"([^"]*"[^"]*")*[^"]*#/;
// WEP needs the shell wifi-scripts and the daemon of the mode built with it: hostapd for an access
// point, wpa_supplicant for a station or an ad-hoc cell. A mesh point takes none. The ucode
// wifi-scripts give hostapd no WEP key, and the SSID runs open.
const WEP_DAEMONS = { "ap": "hostapd", "sta": "wpa_supplicant", "adhoc": "wpa_supplicant", "mesh": null };

const MODE_DAEMON = { "ap": "hostapd", "sta": "wpa_supplicant", "adhoc": "wpa_supplicant", "mesh": "wpa_supplicant" };

// parse_encryption in wifi-scripts sets up psk3 as sae and psk3-mixed as sae-mixed.
const SAME_AS = { "psk3": "sae", "psk3-mixed": "sae-mixed" };

function base_encryption(e) {
	if (type(e) != "string") return "none";
	let base = split(e, "+")[0];
	return SAME_AS[base] ?? base;
}

// netifd reads device and network for wifi-scripts with parse_array, which keeps a list and splits
// an option at any whitespace, a newline too. An empty word names no radio and no network.
function words(v) {
	if (type(v) != "string") return v;
	let out = filter(split(v, /\s+/), (w) => w != "");
	return length(out) > 0 ? out : null;
}

// ap.uc writes a list that uci holds for a text option as its entries joined by spaces.
function joined(v) {
	return (type(v) == "array") ? join(" ", v) : v;
}

// iface_roaming() in wifi-scripts runs in mode ap from WPA2 up, and writes the key holder lists
// only when ft_psk_generate_local is off, which is its default for every mode but psk, psk2 and
// psk-mixed. owe gets no fast transition key management, so hostapd does not cap its nasid.
const BELOW_WPA2 = { "none": true, "wep": true, "wep-open": true, "wep-shared": true, "psk": true, "wpa": true };
const EAP = { "wpa": true, "wpa2": true, "wpa-mixed": true, "wpa3": true, "wpa3-mixed": true, "wpa3-192": true };
const LOCAL_FT_KEYS = { "psk": true, "psk2": true, "psk-mixed": true };
const ROAMING_ENCRYPTION = filter(keys(VALID_ENCRYPTION), (e) => !BELOW_WPA2[base_encryption(e)]);
const FT_ENCRYPTION = filter(ROAMING_ENCRYPTION, (e) => base_encryption(e) != "owe");
const EAP_ENCRYPTION = filter(keys(VALID_ENCRYPTION), (e) => EAP[base_encryption(e)]);
function roaming(v) {
	let base = base_encryption(v.encryption);
	let on = (v.mode ?? "ap") == "ap" && v.ieee80211r === true && !BELOW_WPA2[base];
	return { roams: on, ft: on && base != "owe",
	         key_holders: on && !(v.ft_psk_generate_local ?? LOCAL_FT_KEYS[base] ?? false) };
}

function lookup_ifname(conn, section_name) {
	let status = null;
	try { status = conn.call("network.wireless", "status"); }
	catch (e) { return null; }
	if (type(status) != "object") return null;
	// Match on the authoritative i.section field. Two ifaces on different radios
	// can share an SSID (dual-band networks), so SSID is not a safe fallback.
	// An iface that hasn't been provisioned yet has no i.section entry and
	// genuinely has no runtime; returning null and emitting runtime: {} is
	// the correct behavior.
	for (let radio_name in status) {
		let radio = status[radio_name];
		let ifaces = (type(radio) == "object") ? radio.interfaces : null;
		if (type(ifaces) != "array") continue;
		for (let i in ifaces)
			if (i.section == section_name) return i.ifname ?? null;
	}
	return null;
}

function fetch_runtime(conn, section_name) {
	if (conn == null) return {};
	let ifname = lookup_ifname(conn, section_name);
	if (ifname == null) return {};
	let info = null, assoc = null;
	try { info = conn.call("iwinfo", "info", { device: ifname }); }
	catch (e) {}
	try { assoc = conn.call("iwinfo", "assoclist", { device: ifname }); }
	catch (e) {}
	let out = { ifname: ifname };
	if (type(info) == "object") {
		out.bssid          = info.bssid ?? null;
		out.channel        = info.channel ?? null;
		out.frequency      = info.frequency ?? null;
		out.signal         = info.signal ?? null;
		out.noise          = info.noise ?? null;
		out.txpower_actual = info.txpower ?? null;
	}
	if (type(assoc) == "object" && type(assoc.results) == "array")
		out.assoclist_count = length(assoc.results);
	return out;
}

// LuCI stores none of these flags when it is off. ap.uc writes a line for a stored 0 too, and a
// hostapd built without the option refuses its whole config for that line.
const ON_FLAGS = [ "ieee80211k", "bss_transition", "wnm_sleep_mode", "wnm_sleep_mode_no_keys", "proxy_arp" ];
const WNM_FLAGS = [ "bss_transition", "wnm_sleep_mode", "wnm_sleep_mode_no_keys", "proxy_arp" ];
const SA_QUERY_TIMEOUTS = [ "ieee80211w_max_timeout", "ieee80211w_retry_timeout" ];
const UINT32_MAX = 4294967295;
const TZ_PATTERN = "^.{4,255}$";
const TZ_RULE = "must be 4 to 255 bytes long";

const RADIUS_SERVERS = [ "auth_server", "acct_server" ];
const HOSTAPD_SECRETS = [ "auth_secret", "acct_secret", "dae_secret" ];
// supplicant.uc writes these for a station of any encryption, not only for an EAP one.
const STA_EAP_TEXTS = [ "identity", "anonymous_identity", "password", "ca_cert", "client_cert",
                        "private_key", "private_key_passwd", "subject_match" ];
const STA_EAP_LISTS = [ "altsubject_match", "domain_match", "domain_suffix_match" ];
// wpa_supplicant cuts a network line at the 2000 bytes of its buffer and skips the rest.
// supplicant.uc doubles a text with a non-ASCII byte, which it writes as hex.
const STA_TEXT_MAX = 512;
// What decides which server gets the password of a station, or how the station checks that server. A
// roaming network such as eduroam picks the server from the realm of the outer identity, which is
// `identity` while `anonymous_identity` is unset.
const STA_SERVER_FIELDS = [ "mode", "ssid", "eap_type", "auth", "identity", "anonymous_identity", "ca_cert", "ca_cert_usesystem",
                            "subject_match", ...STA_EAP_LISTS ];
const EAP_TYPES = [ "tls", "ttls", "peap", "fast" ];
const INNER_AUTHS = [ "PAP", "CHAP", "MSCHAP", "MSCHAPV2", "EAP-GTC", "EAP-MD5", "EAP-MSCHAPV2", "EAP-TLS" ];

// wireless.wifi-iface.json names these options twice, and validate.uc moves the value of the alias over
// the other name. For the private key the alias is not the name that LuCI writes, and for the rest it is.
const ALIASES_OVER = { priv_key: "private_key", priv_key_pwd: "private_key_passwd" };
const OTHER_NAMES = {
	...ALIASES_OVER,
	auth_server_addr: "auth_server", auth_server_port: "auth_port", auth_server_shared_secret: "auth_secret",
	acct_server_addr: "acct_server", acct_server_port: "acct_port", acct_server_shared_secret: "acct_secret",
	radius_das_client: "dae_client", radius_das_port: "dae_port", radius_das_secret: "dae_secret",
	assoc_sa_query_max_timeout: "ieee80211w_max_timeout", assoc_sa_query_retry_timeout: "ieee80211w_retry_timeout",
};
function stored_options(section) {
	let out = { ...section };
	for (let other, opt in OTHER_NAMES)
		if (section[other] != null && (ALIASES_OVER[other] || section[opt] == null)) out[opt] = section[other];
	return out;
}

function fromUci(section, conn) {
	section = stored_options(section);
	let anonymous = !!section['.anonymous'];
	return {
		id: section['.name'],
		managed: !anonymous,
		device: words(section.device),
		network: words(section.network),
		// wifi-scripts sets up nothing for a section without a mode (mac80211.sh skips an
		// absent mode as it skips an unknown one), so the read reports null, not an ap that
		// does not exist.
		mode: section.mode ?? null,
		// wifi-scripts quotes the SSID with a template string, which gives a list as its JSON text,
		// and the daemon takes that text as the SSID.
		ssid: (section.ssid == null) ? null : `${section.ssid}`,
		encryption: section.encryption ?? "none",
		disabled: platform_bool(section.disabled, false),
		hidden: platform_bool(section.hidden, false),
		isolate: platform_bool(section.isolate, false),
		ieee80211r: platform_bool(section.ieee80211r, false),
		ft_over_ds: platform_bool(section.ft_over_ds, false),
		// netifd's parse_bool reads a spelling such as `yes` as null, and validate.uc turns that into
		// false, so ap.uc does not pick the default from encryption.
		ft_psk_generate_local: (section.ft_psk_generate_local == null) ? null : platform_bool(section.ft_psk_generate_local, false),
		mobility_domain: joined(section.mobility_domain),
		nasid: joined(section.nasid),
		reassociation_deadline: ucode_int(section.reassociation_deadline),
		r0_key_lifetime: ucode_int(section.r0_key_lifetime),
		r1_key_holder: joined(section.r1_key_holder),
		pmk_r1_push: platform_bool(section.pmk_r1_push, false),
		ieee80211k: platform_bool(section.ieee80211k, false),
		// Unset, wifi-scripts gives both the value of ieee80211k.
		rrm_neighbor_report: (section.rrm_neighbor_report == null) ? null : platform_bool(section.rrm_neighbor_report, false),
		rrm_beacon_report: (section.rrm_beacon_report == null) ? null : platform_bool(section.rrm_beacon_report, false),
		bss_transition: platform_bool(section.bss_transition, false),
		wnm_sleep_mode: platform_bool(section.wnm_sleep_mode, false),
		wnm_sleep_mode_no_keys: platform_bool(section.wnm_sleep_mode_no_keys, false),
		proxy_arp: platform_bool(section.proxy_arp, false),
		time_advertisement: ucode_int(section.time_advertisement) ?? 0,
		time_zone: joined(section.time_zone),
		ieee80211w: ucode_int(section.ieee80211w),
		ieee80211w_max_timeout: ucode_int(section.ieee80211w_max_timeout) ?? 1000,
		ieee80211w_retry_timeout: ucode_int(section.ieee80211w_retry_timeout) ?? 201,
		ocv: ucode_int(section.ocv) ?? 0,
		auth_server: words(section.auth_server),
		auth_port: ucode_int(section.auth_port) ?? 1812,
		has_auth_secret: (section.auth_secret != null && section.auth_secret != ""),
		acct_server: words(section.acct_server),
		acct_port: ucode_int(section.acct_port) ?? 1813,
		has_acct_secret: (section.acct_secret != null && section.acct_secret != ""),
		dynamic_vlan: ucode_int(section.dynamic_vlan) ?? 0,
		dae_client: joined(section.dae_client),
		dae_port: ucode_int(section.dae_port) ?? 3799,
		has_dae_secret: (section.dae_secret != null && section.dae_secret != ""),
		eap_type: joined(section.eap_type),
		auth: joined(section.auth),
		identity: joined(section.identity),
		anonymous_identity: joined(section.anonymous_identity),
		has_password: (section.password != null && section.password != ""),
		ca_cert: joined(section.ca_cert),
		ca_cert_usesystem: platform_bool(section.ca_cert_usesystem, false),
		client_cert: joined(section.client_cert),
		private_key: joined(section.private_key),
		has_private_key_passwd: (section.private_key_passwd != null && section.private_key_passwd != ""),
		subject_match: joined(section.subject_match),
		altsubject_match: words(section.altsubject_match),
		domain_match: words(section.domain_match),
		domain_suffix_match: words(section.domain_suffix_match),
		// Each r0kh and r1kh entry ends with the key that the key holders share, so the
		// lists are write-only like `key`, and a PUT of the read keeps them.
		has_r0kh: section.r0kh != null,
		has_r1kh: section.r1kh != null,
		runtime: fetch_runtime(conn, section['.name']),
		// Always present, and an empty key is not a key. The published schema declares
		// a non-nullable boolean, so the previous absent-or-true form meant a keyless
		// section violated the spec this server ships. Same shape as every sibling
		// write-only flag (network.interfaces, network.wireguard_peers).
		has_key: (section.key != null && section.key != ""),
	};
}

function toUci(json) {
	let out = {};
	// LuCI and `wifi config` store one radio and one network as an option, and LuCI leaves out an
	// SSID whose device is a list, so a PUT of the read keeps a single entry as an option.
	let one = (v) => (type(v) == "array" && length(v) == 1) ? v[0] : v;
	if (json.device != null) out.device = one(json.device);
	if (json.network != null) out.network = one(json.network);
	// Storing ap for a missing mode would turn a station into an access point that broadcasts
	// the station's SSID and key.
	if (json.mode != null) out.mode = json.mode;
	if (json.ssid != null) out.ssid = json.ssid;
	if (json.encryption != null) out.encryption = json.encryption;
	if (json.key != null) out.key = json.key;
	if (json.disabled != null) out.disabled = json.disabled ? "1" : "0";
	if (json.hidden != null) out.hidden = json.hidden ? "1" : "0";
	if (json.isolate != null) out.isolate = json.isolate ? "1" : "0";
	if (json.ieee80211r != null) out.ieee80211r = json.ieee80211r ? "1" : "0";
	if (json.ft_over_ds != null) out.ft_over_ds = json.ft_over_ds ? "1" : "0";
	if (json.ft_psk_generate_local != null)
		out.ft_psk_generate_local = json.ft_psk_generate_local ? "1" : "0";
	if (json.mobility_domain != null) out.mobility_domain = json.mobility_domain;
	if (json.nasid != null) out.nasid = json.nasid;
	if (json.reassociation_deadline != null) out.reassociation_deadline = "" + json.reassociation_deadline;
	if (json.r0_key_lifetime != null) out.r0_key_lifetime = "" + json.r0_key_lifetime;
	if (json.r1_key_holder != null) out.r1_key_holder = json.r1_key_holder;
	if (json.pmk_r1_push != null) out.pmk_r1_push = json.pmk_r1_push ? "1" : "0";
	if (json.r0kh != null) out.r0kh = json.r0kh;
	if (json.r1kh != null) out.r1kh = json.r1kh;
	for (let f in ON_FLAGS)
		if (json[f]) out[f] = "1";
	for (let f in [ "rrm_neighbor_report", "rrm_beacon_report" ])
		if (json[f] != null) out[f] = json[f] ? "1" : "0";
	if (json.time_advertisement) out.time_advertisement = "" + json.time_advertisement;
	if (json.time_zone != null) out.time_zone = json.time_zone;
	for (let f in [ "ieee80211w", ...SA_QUERY_TIMEOUTS ])
		if (json[f] != null) out[f] = "" + json[f];
	if (json.ocv) out.ocv = "" + json.ocv;
	for (let f in RADIUS_SERVERS)
		if (json[f] != null) out[f] = one(json[f]);
	for (let f in [ "auth_port", "acct_port", "dae_port" ])
		if (json[f] != null) out[f] = "" + json[f];
	if (json.dynamic_vlan) out.dynamic_vlan = "" + json.dynamic_vlan;
	for (let f in [ "dae_client", "eap_type", "auth", ...HOSTAPD_SECRETS, ...STA_EAP_TEXTS, ...STA_EAP_LISTS ])
		if (json[f] != null) out[f] = json[f];
	if (json.ca_cert_usesystem) out.ca_cert_usesystem = "1";
	return out;
}

function address_errors(json, eap_server) {
	let errs = [];
	// ap.uc writes no auth_server beside the EAP server inside hostapd.
	let local = eap_server && EAP[base_encryption(json.encryption)];
	for (let f in filter(RADIUS_SERVERS, (f) => type(json[f]) == "array" && !(local && f == "auth_server")))
		for (let i = 0; i < length(json[f]); i++)
			if (!values.is_valid_ip(json[f][i]))
				push(errs, { field: sprintf("%s[%d]", f, i), code: "invalid_format",
				             message: "must be an IP address: hostapd resolves no name, and refuses its whole config for one" });
	if (json.dae_client != null && json.dae_client != "" && !values.is_valid_ip(json.dae_client))
		push(errs, { field: "dae_client", code: "invalid_format",
		             message: "must be one IP address: hostapd resolves no name, and refuses its whole config for one" });
	return errs;
}

// The modes of supplicant.uc that turn management frame protection on, whatever ieee80211w holds.
const PMF_ENCRYPTION = { "owe": true, "sae": true, "sae-mixed": true, "sae-compat": true, "wpa3": true, "wpa3-mixed": true, "wpa3-192": true };

// What breaks the daemon for a combination of fields, or for a stored value that the schema refuses in
// a request (`unsendable`). `live` while the daemon reads it with the radio on. The match lists are
// judged as the one line that supplicant.uc joins them into.
function combination_errors(json, conn, eap_server) {
	let errs = [];
	let mode = json.mode ?? "ap", base = base_encryption(json.encryption);
	let on = json.mode != null && json.disabled !== true;
	let add = (field, code, live, message) => push(errs, { field, code, message, live });

	if (on && mode == "ap" && EAP[base] && !eap_server && !(length(json.auth_server) > 0))
		add("auth_server", "required", true,
		    "is required on an enabled access point with an EAP encryption: hostapd refuses its whole config without a RADIUS server, and the radio stays down");
	if (mode == "ap" && EAP[base] && !BELOW_WPA2[base] && json.ieee80211r === true && json.ft_psk_generate_local !== true
	    && !(json.r0kh && json.r1kh) && !json.auth_secret && !json.key)
		add("ieee80211r", "conflict", on,
		    "needs auth_secret, key, or both r0kh and r1kh on an EAP access point: wifi-scripts cannot derive the key holders without one, and does not set the SSID up");
	for (let f, server in { auth_secret: "auth_server", acct_secret: "acct_server", dae_secret: "dae_client" })
		if (length(json[f]) > LINE_MAX)
			add(f, "out_of_range", on && mode == "ap" && length(json[server]) > 0 && (f != "dae_secret" || !!EAP[base]), TOO_LONG);
	for (let f in [ ...STA_EAP_TEXTS, ...STA_EAP_LISTS ]) {
		let v = (type(json[f]) == "array") ? join(";", json[f]) : json[f];
		if (type(v) != "string") continue;
		let read = on && (mode in [ "sta", "adhoc", "mesh" ]);
		if (length(v) > STA_TEXT_MAX)
			add(f, "out_of_range", read,
			    sprintf("must be at most %d bytes, a list with one byte more for each entry after the first: wpa_supplicant cuts a longer line of its config", STA_TEXT_MAX));
		// supplicant.uc writes a text with such a byte as hex, which holds no comment.
		if (match(v, STA_COMMENT_RE) && !match(v, /[^ -\x7f]/))
			add(f, "invalid_format", read,
			    "must not hold a # after an odd number of double quotes: wpa_supplicant reads the rest of the line as a comment");
	}

	if (!exists(MODE_DAEMON, mode)) return errs;
	let daemon = MODE_DAEMON[mode];
	let lacks = (feature) => conn != null && conn.daemon_feature(daemon, feature) === false;
	let err = (field, live, message) => add(field, "conflict", live, message);

	let unsendable = (field, code, live, message) => push(errs, { field, code, message, live, unsendable: true });
	if (type(json.time_zone) == "string" && !values.whole_match(json.time_zone, regexp(TZ_PATTERN)))
		unsendable("time_zone", "invalid_format", on && mode == "ap", TZ_RULE + ": hostapd refuses its whole config for another length");
	for (let f, valid in { time_advertisement: [ 0, 2 ], ieee80211w: [ 0, 1, 2 ], dynamic_vlan: [ 0, 1, 2 ] })
		if (json[f] != null && !(json[f] in valid))
			unsendable(f, "not_in_enum", on, sprintf("must be one of %s: wifi-scripts stops the setup of the radio for another value", join(", ", valid)));

	for (let f in WNM_FLAGS)
		if (json[f] && mode == "ap" && lacks("eap"))
			err(f, on, "needs the full hostapd: the hostapd of this router is built without it, and refuses its whole config for the option");
	for (let f in (mode == "ap") ? RADIUS_SERVERS : [ ...STA_EAP_TEXTS, ...STA_EAP_LISTS ])
		if (length(json[f]) > 0 && lacks("eap"))
			err(f, on, sprintf("needs a %s built with EAP: the one of this router refuses the option, and does not run the SSID", daemon));
	// ap.uc writes ocv only from WPA2 up.
	let reads_ocv = on && (mode != "ap" || !BELOW_WPA2[base]);
	if (json.ocv && lacks("ocv"))
		err("ocv", reads_ocv, sprintf("needs a %s built with OCV: the one of this router refuses its whole config for the option", daemon));
	else if (json.ocv && json.ieee80211w === 0 && (mode in [ "sta", "adhoc" ]) && !PMF_ENCRYPTION[base])
		err("ocv", reads_ocv, sprintf("must be 0 while ieee80211w is 0 in mode %s: wpa_supplicant refuses its whole config for OCV without management frame protection", mode));
	if (json.ocv == 2 && mode != "ap")
		push(errs, { field: "ocv", code: "conflict", live: false, luci: true,
		             message: "must not be 2 outside mode ap: only an access point has the workaround mode" });
	return errs;
}

function timeout_errors(json) {
	return map(filter(SA_QUERY_TIMEOUTS, (f) => type(json[f]) == "int" && (json[f] < 1 || json[f] > UINT32_MAX)),
	           (f) => ({ field: f, code: "out_of_range",
	                     message: sprintf("must be 1 to %d: wifi-scripts stops the setup of the radio for another value", UINT32_MAX) }));
}

// netifd sets up an SSID on each radio that its device option names, and skips a radio that is
// disabled, that has no type, or that uci does not hold.
function radios(device) {
	return words(device) ?? [];
}

function enabled_radios(json, conn) {
	let enabled = {};
	conn.uci_foreach("wireless", "wifi-device", function(s) {
		if (!platform_bool(s.disabled, false) && type(s.type) == "string" && s.type != "") enabled[s['.name']] = true;
	});
	return filter(radios(json.device), (r) => enabled[r]);
}

function radio_on(json, conn) {
	return conn == null || length(enabled_radios(json, conn)) > 0;
}

// uapi does not model eap_server, the EAP server inside hostapd.
function stored_errors(section, conn) {
	let options = stored_options(section), view = { ...fromUci(section, null) };
	for (let f in [ ...HOSTAPD_SECRETS, "password", "private_key_passwd", "key", "r0kh", "r1kh" ]) view[f] = options[f];
	return combination_errors(view, conn, platform_bool(section.eap_server, false));
}

function validate(json, conn, id, delta, partial) {
	let stored = (id != null && conn != null) ? conn.uci_get("wireless", id) : null;
	// A PUT removes a stored eap_server.
	let had_server = platform_bool(stored?.eap_server, false), eap_server = had_server && partial !== false;
	let errs = [ ...map(address_errors(json, eap_server), (e) => ({ ...e, live: false })),
	             ...combination_errors(json, conn, eap_server) ];
	if (stored == null) errs = filter(errs, (e) => !e.unsendable);
	else if (length(errs) > 0) {
		// A write that leaves a stored value as it is passes, unless it makes the daemon read the value.
		let options = stored_options(stored), view = fromUci(stored, null);
		let old = [ ...map(address_errors(view, had_server), (e) => ({ ...e, live: false })), ...stored_errors(stored, conn) ];
		let new_radio = length(filter(enabled_radios(json, conn), (r) => !(r in radios(view.device)))) > 0;
		errs = filter(errs, function(e) {
			let f = split(e.field, "[")[0];
			if (sprintf("%J", json[f]) != sprintf("%J", exists(view, f) ? view[f] : options[f])) return !e.unsendable;
			return (e.live && new_radio)
				|| !length(filter(old, (o) => o.field == e.field && o.code == e.code && (o.live || !e.live)));
		});
	}

	values.require_present(errs, json, "device");
	if (type(json.device) == "array" && length(json.device) == 0)
		push(errs, { field: "device", code: "required", message: "is required" });

	if (json.mode != null && !VALID_MODES[json.mode])
		push(errs, { field: "mode", code: "not_in_enum",
		             message: "must be one of " + join(", ", WRITE_MODES) });

	if (json.encryption != null && !VALID_ENCRYPTION[json.encryption])
		push(errs, { field: "encryption", code: "not_in_enum",
		             message: "unknown encryption value" });

	// LuCI writes an EAP SSID without a key, since the RADIUS server holds the secret, so only a
	// write that changes the encryption to an EAP mode needs one, and only while the section holds
	// neither the RADIUS secret of an access point nor the EAP method of a station. A body that sends
	// the stored encryption back changes nothing.
	let sent = (delta ?? json).encryption;
	let needs_key = json.encryption != null && !NO_KEY_ENCRYPTION[json.encryption]
	                && (!EAP[base_encryption(json.encryption)]
	                    || (!((json.mode ?? "ap") == "ap" ? json.auth_secret : json.eap_type) && sent != null && (id == null || sent != (conn.uci_get("wireless", id, "encryption") ?? "none"))));
	if (needs_key && (json.key == null || json.key == ""))
		push(errs, { field: "key", code: "required",
		             message: sprintf("is required when encryption is %J", json.encryption) });

	return errs;
}

// The rules on the values that wifi-scripts or a daemon refuses or misreads. wifi-scripts sets up an
// SSID only while the SSID and its radio are enabled, and another writer, such as LuCI, can enable
// either or change the mode, the encryption or the 802.11r options later. So a rule on the value
// alone, such as a newline or a length, reports its error in every mode, and marks it `live: false`
// when the daemon does not read the value now. A rule of one mode, encryption or 802.11r setup, such
// as the 48-byte nasid of fast transition or the grammar of the key holder lists, reports its error
// only there, and marks it `live: false` when the SSID is not set up. wireless/devices runs the
// rules with the radio on for a write that turns the radio on. Only a newline ends a line in
// hostapd's and wpa_supplicant's config readers, and each problem is its own error, so that one
// cannot hide another. With fils, which uapi does not model, ap.uc also writes mobility_domain as the
// erp_domain of an EAP access point, so a newline or a length in it is live there too. erp_domain
// takes any domain, so the form of 4 hex digits is live only with 802.11r.
function rules(json, radio_on, conn) {
	let errs = [];
	// A section with no mode is checked as mode ap, which LuCI and `wifi config` write, but
	// wifi-scripts sets up nothing for it, so none of its errors is live.
	let on = radio_on && json.disabled !== true && json.mode != null;
	let mode = json.mode ?? "ap";
	let base = base_encryption(json.encryption);
	let r = roaming(json);
	let err = (field, code, message, live) => push(errs, { field, code, message, live: !!live });
	// A list key gets to the daemon's config only on an access point with 8 to 64 entries: ap.uc
	// counts entries as bytes, and supplicant.uc writes a list as JSON, which escapes a newline.
	let n = length(json.key);
	let key = (type(json.key) != "array") ? json.key : (mode == "ap" && n >= 8 && n <= 64) ? joined(json.key) : null;
	let nasid = json.nasid, md = json.mobility_domain, r1 = json.r1_key_holder;
	let line = function(field, v, live) {
		if (length(v) > LINE_MAX) err(field, "out_of_range", TOO_LONG, live);
		if (index(v, "\n") >= 0) err(field, "invalid_format", ONE_LINE, live);
	};

	let daemon = WEP_DAEMONS[mode];
	if (match(base, /^wep/) && exists(WEP_DAEMONS, mode) && !(daemon && conn != null && conn.wep_support(daemon)))
		err("encryption", "conflict", daemon
			? sprintf("must not be WEP in mode %s: this router sets WEP up only with the shell wifi-scripts and a %s built with WEP, and would run the SSID without encryption", mode, daemon)
			: "must not be WEP in mode mesh, which takes none: wifi-scripts would set the SSID up without encryption", on);

	// A single quote is valid in an SSID of the other modes.
	let ssid = json.ssid;
	if (SHELL_SSID_MODES[mode] && type(ssid) == "string" && index(ssid, "'") >= 0)
		err("ssid", "invalid_format", "must not hold a single quote in mode monitor, adhoc or mesh", on);
	if (type(ssid) == "string" && length(ssid) > SSID_MAX)
		err("ssid", "out_of_range", sprintf("must be at most %d bytes: hostapd and wpa_supplicant refuse a longer SSID", SSID_MAX),
		    on && (mode in [ "ap", "sta", "adhoc" ]));

	if (type(key) == "string" && index(key, "\n") >= 0)
		err("key", "invalid_format", ONE_LINE, on && KEY_LINE_MODES[base] && (mode in [ "ap", "sta", "adhoc", "mesh" ]));

	// ap.uc gives hostapd a key of 64 bytes as a PSK and one of 8 to 63 as a passphrase, and no key for
	// another length, which it counts in entries for a list. hostapd refuses a PSK that is not hex, and
	// SAE takes only the passphrase.
	let ap_key = (type(json.key) != "array") ? json.key : (n >= 8 && n <= 63) ? joined(json.key) : "";
	if (mode == "ap" && KEY_LINE_MODES[base] && type(ap_key) == "string") {
		let hex = match(ap_key, /^[0-9A-Fa-f]{64}$/) != null;
		if (length(ap_key) < 8 || length(ap_key) > 64)
			err("key", "out_of_range", "must be 8 to 63 bytes, or 64 hex digits, in mode ap: wifi-scripts gives hostapd no key for another length", on);
		else if (length(ap_key) == 64 && !hex)
			err("key", "invalid_format", "must be hex digits when it is 64 bytes long in mode ap: wifi-scripts gives it to hostapd as a PSK", on);
		else if (hex && base == "sae")
			err("key", "conflict", "must not be 64 hex digits with encryption sae in mode ap: hostapd takes it as a PSK, and SAE needs a passphrase", on);
	}

	// The shell wifi-scripts gave wpa_supplicant a key of 64 hex digits as a PSK. supplicant.uc quotes
	// every key, which makes it a passphrase over the 63 bytes that wpa_supplicant takes. That is an
	// upstream regression, and refusing such a key here goes when wifi-scripts fixes it.
	if (type(key) == "string" && (mode in [ "sta", "adhoc" ]) && STA_PSK_MODES[base]) {
		if (length(key) < 8 || length(key) > 63)
			err("key", "out_of_range", "must be 8 to 63 bytes in mode sta or adhoc: wifi-scripts gives wpa_supplicant every key as a passphrase, a key of 64 hex digits too", on);
		if (match(key, /[\x01-\x09\x0b-\x1f\x7f]/))
			err("key", "invalid_format", "must not hold a control character in mode sta or adhoc: wpa_supplicant refuses a passphrase with one", on);
	}
	if (type(key) == "string" && (mode in [ "sta", "adhoc", "mesh" ]) && KEY_LINE_MODES[base] && match(key, STA_COMMENT_RE))
		err("key", "invalid_format", "must not hold a # after an odd number of double quotes in mode sta, adhoc or mesh: wpa_supplicant reads the rest of the key as a comment", on);

	// owe gets no fast transition. Without both key holder lists, wifi-scripts derives them from the
	// key, which owe does not have, and reports the setup as failed with FT_KEY_CANT_BE_DERIVED.
	if (mode == "ap" && json.ieee80211r === true && base == "owe")
		err("ieee80211r", "conflict", "must be off with encryption owe in mode ap: owe gets no fast transition, and wifi-scripts reports the setup as failed unless both key holder lists are set", on);

	// validate.uc stops the setup of the radio and all its SSIDs for a value outside this range on any
	// enabled SSID that wifi-scripts sets up.
	let rd = json.reassociation_deadline;
	if (type(rd) == "int" && (rd < 1000 || rd > 65535))
		err("reassociation_deadline", "out_of_range", "must be 1000 to 65535: wifi-scripts stops the setup of the radio for another value",
		    on && (mode in [ "ap", "sta", "adhoc", "mesh" ]));
	// A disabled SSID stops no radio, so a write can keep the value there, or disable the SSID with it.
	if (json.disabled !== true)
		for (let e in timeout_errors(json))
			err(e.field, e.code, e.message, on && (mode in [ "ap", "sta", "adhoc", "mesh" ]));
	if (type(json.r0_key_lifetime) == "int" && json.r0_key_lifetime < 0)
		err("r0_key_lifetime", "out_of_range", "must be at least 0", on && r.key_holders);

	if (type(md) == "string") {
		line("mobility_domain", md, on && (r.roams || (mode == "ap" && EAP[base])));
		if (!values.whole_match(md, MD_RE))
			err("mobility_domain", "invalid_format", "must be 4 hex digits: hostapd refuses its whole config for another mobility domain", on && r.roams);
	}
	if (type(r1) == "string") {
		line("r1_key_holder", r1, on && r.key_holders);
		if (!values.whole_match(r1, R1KH_ID_RE))
			err("r1_key_holder", "invalid_format", "must be 12 hex digits: hostapd refuses its whole config for another R1 key holder", on && r.key_holders);
	}

	// hostapd reads the servers on every access point, and dae_client only beside its secret with EAP.
	let eap_server = conn != null && json.id != null && platform_bool(conn.uci_get("wireless", json.id, "eap_server"), false);
	for (let e in (mode == "ap") ? address_errors(json, eap_server) : [])
		if (e.field != "dae_client" || (EAP[base] && json.dae_secret))
			err(e.field, e.code, e.message, on);

	if (type(nasid) == "string") {
		line("nasid", nasid, on && mode == "ap");
		if (r.ft && length(nasid) > NASID_MAX)
			err("nasid", "out_of_range",
			    sprintf("must be at most %d bytes with 802.11r on: hostapd refuses a longer NAS identifier for fast transition", NASID_MAX), on);
		if (mode == "ap" && EAP[base] && length(nasid) > RADIUS_NASID_MAX)
			err("nasid", "out_of_range",
			    sprintf("must be at most %d bytes on an EAP access point: hostapd cannot send a longer NAS-Identifier to the RADIUS server", RADIUS_NASID_MAX), on);
	}

	// Each entry ends with the key that the key holders share, so no message names it. uci can
	// hold a list as an option, which netifd splits on every whitespace, a newline included, with
	// no trim, so a leading space gives an empty entry. hostapd reads the lists only with fast
	// transition and ft_psk_generate_local off, so the grammar applies only then.
	for (let field, kh in KEY_HOLDERS) {
		let v = json[field];
		let list = (type(v) == "string") ? split(v, /\s+/) : (type(v) == "array") ? v : [];
		for (let i = 0; i < length(list); i++) {
			let e = list[i], f = sprintf("%s[%d]", field, i);
			if (type(e) != "string") continue;
			line(f, e, on && r.key_holders);
			if (r.key_holders && !match(e, kh.re)) err(f, "invalid_format", kh.message, on);
		}
	}

	return errs;
}

function validate_new(json, conn) {
	return rules(json, radio_on(json, conn), conn);
}

// The stored values that stop the daemon or the radio, and that block no write which leaves them as
// they are.
function sweep_errors(section, conn) {
	let json = fromUci(section, null);
	let radio = radio_on(json, conn);
	let errs = map(filter(stored_errors(section, conn), (e) => !e.luci),
	               (e) => ({ field: e.field, code: e.code, message: e.message, live: e.live && radio }));
	if (json.disabled === true)
		for (let e in timeout_errors(json)) push(errs, { ...e, live: false });
	return errs;
}

const FULL_HOSTAPD = "It needs the full hostapd. A write that turns it on in mode ap answers `conflict` when the hostapd of the router is built without it, which `hostapd -veap` tells, as in LuCI.";

const CLEAR_ON_SWITCH = { auth_server: [ "auth_secret" ], acct_server: [ "acct_secret" ], dae_client: [ "dae_secret" ] };
for (let f in STA_SERVER_FIELDS) CLEAR_ON_SWITCH[f] = [ "password" ];
// No server gets a password that is stored beside another encryption, so the change to EAP would give
// it out. A change between two EAP modes gives it to the same server.
function clear_on_switch(json, old) {
	let eap = (v) => !!EAP[base_encryption(v.encryption)];
	return (eap(json) && !eap(old)) ? { ...CLEAR_ON_SWITCH, encryption: [ "password" ] } : CLEAR_ON_SWITCH;
}

const SERVER_BUILD = "A write that sets it in mode ap answers `conflict` when the hostapd of the router is built without EAP, and so without RADIUS";
const SERVER_SECRET = (server) => sprintf("A null, or a write that leaves it out, keeps the stored secret, and an empty string removes it. A write that changes `%s` removes it too, unless it sends the secret, so that a new server does not get the secret of the old one. At most %d bytes", server, LINE_MAX);
const STA_VARIANT = "The shell wifi-scripts do not read the EAP options of a station with wpa3-mixed, and the ucode ones read them with every EAP mode";
const STA_TEXT = sprintf("At most %d bytes, with no `#` after an odd number of double quotes, which wpa_supplicant reads as a comment. A write that sets it in mode sta, adhoc or mesh answers `conflict` when wpa_supplicant is built without EAP", STA_TEXT_MAX);
const STA_LIST = sprintf("A read splits a stored string at any whitespace, as netifd does. wifi-scripts joins the entries with `;` into one text, which follows the rules of `subject_match`: at most %d bytes in all", STA_TEXT_MAX);

return {
	package: "wireless",
	type: "wifi-iface",
	reload: ["network"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	validate_new: validate_new,
	sweep_errors: sweep_errors,
	stored_errors: stored_errors,
	// A secret is shared with one server, so it does not follow the SSID to another one.
	clear_on_switch: clear_on_switch,
	other_names: OTHER_NAMES,
	stored_options: stored_options,
	rules: rules,
	radios: radios,
	openapi_singular: "wireless interface",
	openapi_required: ["device"],
	openapi_conditional: [
		{ if:   { properties: { encryption: { enum: KEY_ENCRYPTION } },
		          required: ["encryption"] },
		  then: { required: ["key"] } },
	],
	openapi_write_conditional: [
		{ if:   { properties: { mode: { const: "ap" }, ieee80211r: { const: true }, encryption: { enum: FT_ENCRYPTION } },
		          required: [ "mode", "ieee80211r", "encryption" ] },
		  then: { properties: { nasid: { maxLength: NASID_MAX } } } },
		{ if:   { properties: { mode: { const: "ap" }, encryption: { enum: EAP_ENCRYPTION } },
		          required: [ "mode", "encryption" ] },
		  then: { properties: { nasid: { maxLength: RADIUS_NASID_MAX } } } },
		{ if:   { properties: { mode: { const: "ap" }, ieee80211r: { const: true }, encryption: { enum: ROAMING_ENCRYPTION },
		                        ft_psk_generate_local: { const: false } },
		          required: [ "mode", "ieee80211r", "encryption", "ft_psk_generate_local" ] },
		  then: { properties: { r0kh: { items: { pattern: R0KH_PATTERN } }, r1kh: { items: { pattern: R1KH_PATTERN } } } } },
	],
	openapi_runtime: {
		type: "object",
		description: "Populated from ubus iwinfo info/assoclist for the runtime interface that backs this uci section; empty {} when the iface has not been provisioned yet.",
		properties: {
			ifname:          { type: "string" },
			bssid:           { type: ["string", "null"] },
			channel:         { type: ["integer", "null"] },
			frequency:       { type: ["integer", "null"] },
			signal:          { type: ["integer", "null"] },
			noise:           { type: ["integer", "null"] },
			txpower_actual:  { type: ["integer", "null"] },
			assoclist_count: { type: "integer", minimum: 0 },
		},
	},
	schema_properties: {
		device:     { "x-uapi-read-nullable": true, type: [ "string", "array" ], items: { type: "string" },
		              "x-uapi-read": { type: [ "array", "null" ] },
		              description: "Radios (wireless/devices ids) of this SSID. netifd sets the SSID up on each radio that the option names, as a list or as words split at any whitespace, and a read gives these radios as an array. A write takes a string of words or a list, and stores one radio as a string, as LuCI and `wifi config` write it" },
		network:    { type: [ "string", "array", "null" ], items: { type: "string" },
		              "x-uapi-read": { type: [ "array", "null" ] },
		              description: "Network interfaces this SSID bridges into. netifd attaches the SSID to each network that the option names, as a list or as words split at any whitespace, and a read gives these networks as an array. A write takes a string of words or a list, and stores one network as a string, as LuCI writes it" },
		mode:       { type: ["string", "null"], enum: [ ...keys(VALID_MODES), null ], "x-uapi-write": { enum: [ ...WRITE_MODES, null ] },
		              description: "A section without a mode reads null: wifi-scripts sets up nothing for it. A null on write removes the option. A write refuses mode wds, for which wifi-scripts sets up no interface; LuCI writes a WDS access point or station as mode ap or sta with option wds. A read reports a stored wds or ahdemo, which wifi-scripts skips as it skips a section without a mode, and which is no error." },
		ssid:       { type: [ "string", "null" ], "x-uapi-write": { maxLength: SSID_MAX },
		              description: sprintf("SSID broadcast (or joined in sta mode). A write refuses more than %d bytes, which hostapd and wpa_supplicant refuse in mode ap, sta and adhoc. uapi counts bytes, so a non-ASCII character counts for more than one. In mode monitor, adhoc or mesh, it must not hold a single quote. wifi-scripts gives the daemon a list that uci holds as the JSON text of the list, such as `[ \"home\", \"net\" ]`, and a read gives that text", SSID_MAX) },
		encryption: { type: "string", enum: keys(VALID_ENCRYPTION), default: "none",
		              description: "Security of the SSID. wifi-scripts sets up psk3 and psk3-mixed as sae and sae-mixed, and wpa-mixed as WPA and WPA2 with EAP. A forced cipher follows a `+`, as LuCI writes it. A write refuses wep with `conflict` unless the router sets WEP up. That needs the shell wifi-scripts, which OpenWrt builds only without `CONFIG_WIFI_SCRIPTS_UCODE`, and the daemon of the mode built with WEP: hostapd in mode ap, and wpa_supplicant in mode sta or adhoc. uapi asks `hostapd -vwep` or `wpa_supplicant -vwep`, as LuCI does. It refuses wep in mode mesh, which takes none. The ucode wifi-scripts, which OpenWrt builds by default, give the daemon no WEP key, and the SSID runs without encryption. The rule covers the wep-open and wep-shared that LuCI writes, and any stored value that starts with wep. A stored WEP value blocks every write of the SSID" },
		key:        { type: "string", writeOnly: true,
		              description: "Encryption passphrase; accepted on write, masked on read. A null, or a write that leaves it out, keeps the stored key, and an empty string removes it, unless the encryption needs a key. Required for every encryption other than none, wep and owe when no key is stored yet, which validate() enforces. A stored EAP SSID without a key, as LuCI writes it, is no error, and a write that changes the encryption to an EAP mode needs one, unless the section then holds `auth_secret` in mode ap or `eap_type` in another mode. It is not a schema conditional, because a read-modify-write body cannot carry a masked field. A key with a newline is refused, because wifi-scripts writes it into the daemon's config as one line. With psk, psk2, psk-mixed, sae, sae-mixed, sae-compat, psk3 or psk3-mixed, a write also refuses a key that the daemon refuses or misreads. In mode ap, the key must be 8 to 63 bytes, or 64 hex digits other than with plain sae. In mode sta or adhoc, other than with plain sae, the key must be 8 to 63 bytes with no control character, because wifi-scripts gives wpa_supplicant every key as a passphrase, a key of 64 hex digits too. In mode sta, adhoc or mesh, the key must not hold a `#` after an odd number of double quotes. uapi counts bytes. A write answers 422 while the stored key holds such a problem, also on a disabled SSID" },
		has_key:    { type: "boolean", readOnly: true,
		              description: "True if a key is configured (cleartext never returned)" },
		disabled:   { type: "boolean", default: false,
		              description: "Disable this iface at boot. wifi-scripts sets an SSID up only while it has a `mode`, the SSID and a radio that `device` names are enabled, and that radio has a `type`, and the daemons read its values only then. A write sets the SSID up when it enables the SSID on an enabled radio, or moves an enabled SSID from a radio that is off or missing to an enabled one. A move between two enabled radios is checked only for the stored options that block no other write, such as `time_advertisement`. wireless/devices refuses a write that turns a radio on while an enabled SSID of the radio with a `mode` holds a value that wifi-scripts or a daemon refuses, as the other fields describe" },
		hidden:     { type: "boolean", default: false,
		              description: "Suppress SSID in beacon frames" },
		isolate:    { type: "boolean", default: false,
		              description: "Block station-to-station traffic on this AP" },
		ieee80211r: { type: "boolean", default: false,
		              description: "802.11r fast BSS transition between the access points of one mobility domain" },
		ft_over_ds: { type: "boolean", default: false,
		              description: "802.11r over the distribution system instead of over the air" },
		ft_psk_generate_local: { "x-uapi-read-nullable": true, type: "boolean",
		              description: "Generate the 802.11r keys locally instead of using the R0/R1 key holders. Unset means true when `encryption` is psk2 or psk-mixed, with or without a forced cipher, and false otherwise. A stored value other than 1, true, 0 or false reads as false, as wifi-scripts takes it. 802.11r needs WPA2 or later, so plain psk gets no fast transition at all" },
		mobility_domain: { type: [ "string", "null" ], "x-uapi-write": { pattern: MD_PATTERN },
		              description: "802.11r mobility domain, 4 hex digits. Unset, wifi-scripts derives it from the SSID. With 802.11r, hostapd refuses its whole config for another form, which a write refuses also without 802.11r. wifi-scripts writes a list that uci holds as its entries joined by spaces, and a read gives that text" },
		nasid:      { type: [ "string", "null" ], "x-uapi-write": { maxLength: LINE_MAX },
		              description: sprintf("NAS identifier of this access point, which wifi-scripts passes to hostapd as nas_identifier in mode ap: the 802.11r R0KH-ID, and the RADIUS NAS-Identifier. Unset, hostapd uses the BSSID without colons. A write refuses a newline and more than %d bytes, more than %d with fast transition, which needs mode ap, ieee80211r and WPA2 or later other than owe, and more than %d on an EAP access point, the limit of the RADIUS attribute. uapi counts bytes, so a non-ASCII character counts for more than one. Another access point can list it in r0kh only with at most 47 bytes and no space or comma. wifi-scripts writes a list that uci holds as its entries joined by spaces, and a read gives that text", LINE_MAX, NASID_MAX, RADIUS_NASID_MAX) },
		reassociation_deadline: { type: ["integer", "null"], "x-uapi-write": { minimum: 1000, maximum: 65535 },
		              description: "802.11r reassociation deadline in time units of 1.024 ms, from 1000 to 65535. Unset, wifi-scripts uses 20000. A read gives the number that wifi-scripts reads from the stored text: ` 500` is 500, `0x10` is 16, a fraction is cut, and other text is 0, as hostapd reads it. wifi-scripts stops the setup of the radio, with all its SSIDs, for a value outside the range on an enabled SSID in mode ap, sta, adhoc or mesh. A write refuses such a value also on a disabled SSID or in another mode" },
		r0_key_lifetime: { type: ["integer", "null"], "x-uapi-write": { minimum: 0 },
		              description: "802.11r lifetime of the PMK-R0 in minutes, 0 or more. Unset, hostapd uses 14 days (20160 minutes). 0 turns the timeout off. A read gives the number that wifi-scripts reads from the stored text, as for reassociation_deadline" },
		r1_key_holder: { type: [ "string", "null" ], "x-uapi-write": { pattern: R1KH_ID_PATTERN },
		              description: "802.11r R1 key holder id, 12 hex digits. Unset, hostapd derives it from the BSSID. hostapd refuses its whole config for another form, which a write refuses also where hostapd does not read it. wifi-scripts writes a list that uci holds as its entries joined by spaces, and a read gives that text" },
		pmk_r1_push: { type: "boolean", default: false,
		              description: "Push the PMK-R1 to the other key holders instead of waiting for them to pull it" },
		ieee80211k: { type: "boolean", default: false,
		              description: "802.11k radio resource measurement of an access point. It turns on the two reports below, unless one is set to false." },
		rrm_neighbor_report: { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "boolean",
		              description: "802.11k neighbor report. Unset, it follows `ieee80211k`. True turns it on also with `ieee80211k` off." },
		rrm_beacon_report: { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "boolean",
		              description: "802.11k beacon report. Unset, it follows `ieee80211k`. True turns it on also with `ieee80211k` off." },
		bss_transition: { type: "boolean", default: false,
		              description: "802.11v BSS transition management, with which an access point asks a station to roam. " + FULL_HOSTAPD },
		wnm_sleep_mode: { type: "boolean", default: false,
		              description: "802.11v WNM sleep mode, a longer sleep for stations. " + FULL_HOSTAPD },
		wnm_sleep_mode_no_keys: { type: "boolean", default: false,
		              description: "Send no group key in the answer that ends a WNM sleep, a workaround for stations that take a key reinstallation there. It matters only with `wnm_sleep_mode`. " + FULL_HOSTAPD },
		time_advertisement: { type: "integer", default: 0, "x-uapi-write": { enum: [ 0, 2 ] },
		              description: "802.11v time advertisement in management frames: 0 off, 2 the UTC time. A read gives the number that wifi-scripts reads from the stored text. wifi-scripts stops the setup of the radio for a value other than 0 and 2." },
		time_zone:  { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { pattern: TZ_PATTERN, "x-uapi-pattern-message": TZ_RULE },
		              description: "Local time zone that the access point advertises, as a POSIX TZ string such as `CET-1CEST,M3.5.0,M10.5.0/3`. LuCI shows it with `time_advertisement` 2. A write takes 4 to 255 bytes, the lengths that hostapd takes, so `UTC` is refused and `UTC0` is not." },
		proxy_arp:  { type: "boolean", default: false,
		              description: "802.11v proxy ARP: the access point answers ARP requests for its stations, which can then stay asleep. The ucode wifi-scripts also turn station isolation on with it, whatever `isolate` holds. " + FULL_HOSTAPD },
		ieee80211w: { type: [ "integer", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { enum: [ 0, 1, 2, null ] },
		              description: "802.11w management frame protection: 0 off, 1 optional, 2 required. It needs WPA2 or later. Unset, wifi-scripts takes 2 with sae, owe, wpa3 and wpa3-192, 1 with sae-mixed and wpa3-mixed, and 1 on an access point with an EHT `htmode`, except with sae-compat. It takes 0 otherwise. The ucode wifi-scripts take 2 where that is the default, and for each access point on 6 GHz, whatever is stored. A read gives the stored number, and wifi-scripts stops the setup of the radio for one outside 0 to 2." },
		ieee80211w_max_timeout: { type: "integer", default: 1000, "x-uapi-write": { minimum: 1, maximum: UINT32_MAX },
		              description: "802.11w association SA query maximum timeout of an access point, in time units of 1.024 ms, from 1 to 4294967295. It applies only with management frame protection. wifi-scripts stops the setup of the radio, with all its SSIDs, for a value outside the range on an enabled SSID, also without the protection. A write then refuses it, but passes on a disabled SSID." },
		ieee80211w_retry_timeout: { type: "integer", default: 201, "x-uapi-write": { minimum: 1, maximum: UINT32_MAX },
		              description: "802.11w association SA query retry timeout of an access point, in time units of 1.024 ms, from 1 to 4294967295. It applies only with management frame protection. wifi-scripts stops the setup of the radio, with all its SSIDs, for a value outside the range on an enabled SSID, also without the protection. A write then refuses it, but passes on a disabled SSID." },
		ocv:        { type: "integer", default: 0, "x-uapi-write": { enum: [ 0, 1, 2 ] },
		              description: "Operating channel validation: 0 off, 1 on, 2 on with the workaround for stations that claim OCV and send no channel information. It needs management frame protection, which the ucode wifi-scripts turn on as optional on an access point when it is off. A write refuses 2 outside mode ap, as LuCI does, refuses 1 and 2 with `conflict` when the daemon of the mode is built without OCV, and refuses them in mode sta and adhoc while `ieee80211w` is 0, unless the encryption turns the protection on." },
		auth_server: { type: [ "array", "null" ], items: { type: "string" },
		              description: "RADIUS authentication servers of an access point, as IP addresses. netifd takes a list or words split at any whitespace, and a read gives an array. A write stores one server as a string, as LuCI does. hostapd tries the servers in order, all on `auth_port` with `auth_secret`. An enabled access point with an EAP `encryption` needs one, or hostapd refuses its whole config, and a write that leaves none is refused. A section that already has none takes other writes, and so does a PATCH of one with `eap_server`. A write refuses a host name, for which hostapd also refuses its whole config, and a stored one on an access point blocks each write that keeps it. On an access point without EAP, wifi-scripts also asks this server to accept each MAC address. " + SERVER_BUILD },
		auth_port:  { type: "integer", default: 1812, "x-uapi-write": { minimum: 1, maximum: 65535 },
		              description: "Port of the RADIUS authentication servers" },
		auth_secret: { type: "string", writeOnly: true, "x-uapi-write": { maxLength: LINE_MAX },
		              description: "Secret shared with the RADIUS authentication servers, accepted on write, masked on read. " + SERVER_SECRET("auth_server") },
		has_auth_secret: { type: "boolean", readOnly: true,
		              description: "True if auth_secret is configured (never returned)" },
		acct_server: { type: [ "array", "null" ], items: { type: "string" },
		              description: "RADIUS accounting servers of an access point, as IP addresses, read and stored as `auth_server` is. " + SERVER_BUILD },
		acct_port:  { type: "integer", default: 1813, "x-uapi-write": { minimum: 1, maximum: 65535 },
		              description: "Port of the RADIUS accounting servers" },
		acct_secret: { type: "string", writeOnly: true, "x-uapi-write": { maxLength: LINE_MAX },
		              description: "Secret shared with the RADIUS accounting servers, accepted on write, masked on read. " + SERVER_SECRET("acct_server") },
		has_acct_secret: { type: "boolean", readOnly: true,
		              description: "True if acct_secret is configured (never returned)" },
		dynamic_vlan: { type: "integer", default: 0, "x-uapi-write": { enum: [ 0, 1, 2 ] },
		              description: "VLAN of each station from the RADIUS server: 0 off, 1 optional, 2 required, which rejects a station without one. wifi-scripts stops the setup of the radio for another value" },
		dae_client: { type: [ "string", "null" ], "x-uapi-clear-on-omit": true,
		              description: "IP address of the host that can send Disconnect and CoA requests (RFC 5176) to an EAP access point. wifi-scripts opens `dae_port` only with both this and `dae_secret`" },
		dae_port:   { type: "integer", default: 3799, "x-uapi-write": { minimum: 1, maximum: 65535 },
		              description: "UDP port on which hostapd takes the requests of `dae_client`" },
		dae_secret: { type: "string", writeOnly: true, "x-uapi-write": { maxLength: LINE_MAX },
		              description: "Secret shared with `dae_client`, accepted on write, masked on read. " + SERVER_SECRET("dae_client") },
		has_dae_secret: { type: "boolean", readOnly: true,
		              description: "True if dae_secret is configured (never returned)" },
		eap_type:   { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { enum: [ ...EAP_TYPES, null ] },
		              description: "EAP method of a station with an EAP `encryption`. " + STA_VARIANT },
		auth:       { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { enum: [ ...INNER_AUTHS, null ] },
		              description: "Inner authentication of a station with `eap_type` ttls, peap or fast. Unset, wifi-scripts takes MSCHAPV2. PAP, CHAP and MSCHAP work only with ttls. uapi does not model the options of the inner certificate that EAP-TLS reads, such as `client_cert2`" },
		identity:   { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "EAP identity of a station. " + STA_TEXT },
		anonymous_identity: { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Identity that a station sends outside the TLS tunnel. " + STA_TEXT },
		password:   { type: "string", writeOnly: true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "EAP password of a station, accepted on write, masked on read. A null, or a write that leaves it out, keeps the stored password, and an empty string removes it. A write that changes " + join(", ", map(STA_SERVER_FIELDS, (f) => "`" + f + "`")) + ", or changes `encryption` to an EAP mode from another one, removes it too, unless it sends the password, so that another server does not get it. " + STA_TEXT },
		has_password: { type: "boolean", readOnly: true,
		              description: "True if password is configured (never returned)" },
		ca_cert:    { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Path on the router of the CA certificate that signs the certificate of the RADIUS server. Without it and `ca_cert_usesystem`, a station accepts any server and can give it the password. " + STA_TEXT },
		ca_cert_usesystem: { type: "boolean", default: false,
		              description: "Check the server against the CA bundle of the system in place of `ca_cert`. wifi-scripts ignores it when `/etc/ssl/certs/ca-certificates.crt` of the ca-bundle package is missing" },
		client_cert: { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Path on the router of the client certificate, for `eap_type` tls. " + STA_TEXT },
		private_key: { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Path on the router of the private key of `client_cert`. LuCI writes this option. The ucode wifi-scripts also read `priv_key`, which wins over it, and the shell ones read only `priv_key`. A read gives a stored `priv_key`, and a write of this field removes it. " + STA_TEXT },
		private_key_passwd: { type: "string", writeOnly: true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Passphrase of `private_key`, accepted on write, masked on read. `priv_key_pwd` is to it what `priv_key` is to `private_key`. A null, or a write that leaves it out, keeps the stored one, and an empty string removes it. " + STA_TEXT },
		has_private_key_passwd: { type: "boolean", readOnly: true,
		              description: "True if private_key_passwd is configured (never returned)" },
		subject_match: { type: [ "string", "null" ], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: STA_TEXT_MAX },
		              description: "Text that the subject of the server certificate must hold, such as `/CN=wifi.example.com`. " + STA_TEXT },
		altsubject_match: { type: [ "array", "null" ], items: { type: "string" },
		              description: "Alternative names of which the server certificate must hold one, such as `DNS:wifi.example.com`. " + STA_LIST },
		domain_match: { type: [ "array", "null" ], items: { type: "string" },
		              description: "Full domain names of which the server certificate must hold one. " + STA_LIST },
		domain_suffix_match: { type: [ "array", "null" ], items: { type: "string" },
		              description: "Domain names of which one must be the name in the server certificate or a parent domain of it. " + STA_LIST },
		r0kh:       { type: "array", items: { type: "string", "x-uapi-write": { maxLength: LINE_MAX } }, writeOnly: true,
		              description: "802.11r R0 key holders as `<MAC>,<NAS id>,<key>` entries, accepted on write, masked on read. A null, or a write that leaves it out, keeps the stored entries, and an empty list removes them. An entry takes no newline and at most 1024 bytes, and while hostapd reads the lists, the form that hostapd parses. Unset with ft_psk_generate_local off, wifi-scripts derives one entry from the mobility domain and the key" },
		has_r0kh:   { type: "boolean", readOnly: true,
		              description: "True if r0kh is configured (the entries are never returned)" },
		r1kh:       { type: "array", items: { type: "string", "x-uapi-write": { maxLength: LINE_MAX } }, writeOnly: true,
		              description: "802.11r R1 key holders as `<MAC>,<R1KH id>,<key>` entries, accepted on write, masked on read. A null, or a write that leaves it out, keeps the stored entries, and an empty list removes them. An entry takes no newline and at most 1024 bytes, and while hostapd reads the lists, the form that hostapd parses" },
		has_r1kh:   { type: "boolean", readOnly: true,
		              description: "True if r1kh is configured (the entries are never returned)" },
	},
};
