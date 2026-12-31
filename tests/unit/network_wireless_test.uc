let t = require('harness');
let handler = require('handler');
let ubus = require('bus');

let netdev = loadfile('src/resources/network.devices.uc')();
let widev = loadfile('src/resources/wireless.devices.uc')();
let wiface = loadfile('src/resources/wireless.interfaces.uc')();

function full_validate(r, body, conn) {
	let out = [];
	for (let e in handler.check_schema_types(r.schema_properties, body)) push(out, e);
	for (let e in r.validate(body, conn)) push(out, e);
	for (let e in (r.validate_new != null) ? r.validate_new(body) : []) push(out, e);
	return out;
}

t.describe('network.devices', () => {
	t.it('contract', () => {
		t.assert_equal(netdev.package, "network");
		t.assert_equal(netdev.type, "device");
	});

	t.it('fromUci surfaces bridge ports as a list', () => {
		let r = netdev.fromUci({ '.name': 'br_lan', '.anonymous': false, '.type': 'device',
		                         name: 'br-lan', type: 'bridge', ports: ['eth0', 'eth1'] });
		t.assert_deep_equal(r.ports, ['eth0', 'eth1']);
	});

	t.it('fromUci reads scalar ports as words and a hex mtu, as netifd does', () => {
		let r = netdev.fromUci({ '.name': 'br_x', '.anonymous': false, '.type': 'device',
		                         name: 'br-x', type: 'bridge', ports: 'eth0 eth1', mtu: '0x5dc' });
		t.assert_deep_equal(r.ports, ['eth0', 'eth1']);
		t.assert_equal(r.mtu, 1500);
	});

	t.it('validate refuses an mtu below 68, which netifd ignores, and reads a stored one as it is', () => {
		let mtu_codes = (mtu) => map(filter(netdev.validate({ name: 'br-x', type: 'bridge', mtu }, null),
		                                    (e) => e.field == 'mtu'), (e) => e.code);
		t.assert_deep_equal(mtu_codes(60), [ 'out_of_range' ]);
		t.assert_deep_equal(mtu_codes(68), []);
		t.assert_equal(netdev.fromUci({ '.name': 'br_x', '.anonymous': false, '.type': 'device',
		                                name: 'br-x', type: 'bridge', mtu: '60' }).mtu, 60);
	});

	t.it('validate accepts a portless bridge (members added later)', () => {
		let errs = netdev.validate({ name: 'br-tf', type: 'bridge' }, null);
		let pe = filter(errs, function(e) { return e.field == "ports"; });
		t.assert_equal(length(pe), 0);
	});

	t.it('validate accepts a bridge with an explicit empty ports list', () => {
		let errs = netdev.validate({ name: 'br-tf', type: 'bridge', ports: [] }, null);
		let pe = filter(errs, function(e) { return e.field == "ports"; });
		t.assert_equal(length(pe), 0);
	});

	t.it('validate requires vid when type is 8021q', () => {
		let errs = netdev.validate({ name: 'lan.10', type: '8021q' }, null);
		let ve = filter(errs, function(e) { return e.field == "vid"; });
		t.assert_equal(ve[0].code, 'required');
	});

	// netifd sets up a type that it does not know as a plain device, and LuCI writes bonding and vrf.
	t.it('a request refuses a type that uapi does not write, and a stored one is no error', () => {
		let te = (props) => map(filter(handler.check_schema_types(props, { name: 'x', type: 'bonding' }), (e) => e.field == "type"), (e) => e.code);
		t.assert_deep_equal(te(handler.request_properties(netdev.schema_properties)), [ 'not_in_enum' ]);
		t.assert_deep_equal(te(netdev.schema_properties), []);
		t.assert_deep_equal(netdev.validate({ name: 'x', type: 'bonding' }, null), []);
	});

	t.it('validate accepts a type-less options-override section (stock macaddr override)', () => {
		// config_generate emits anonymous `config device` sections with only
		// name + macaddr on some targets; requiring type would be stricter
		// than the platform.
		let errs = full_validate(netdev, { name: 'wan', macaddr: '00:11:22:33:44:55' }, null);
		let te = filter(errs, function(e) { return e.field == "type"; });
		t.assert_equal(length(te), 0);
	});
});

t.describe('wireless writes on a router without a radio', () => {
	let tx = {
		acquire: function() { return {}; }, release: function() {},
		reload: function() { return null; }, check_services: function() { return null; },
	};
	let ctx = { request_id: "01hx0000000000000000000000" };
	for (let c in [
		[ widev, { type: "mac80211" } ],
		[ wiface, { device: "radio0", mode: "ap", ssid: "x", network: "lan" } ],
	]) {
		t.it(sprintf("%s: a POST answers 503 config_missing and stores nothing", c[0].type), () => {
			let conn = ubus.stub({ uci: {}, missing_packages: [ "wireless" ] });
			let r = handler.make(c[0], { tx }).create(conn, ctx, c[1]);
			t.assert_equal(r.status, 503);
			t.assert_equal(r.body.code, "config_missing");
			t.assert_true(match(r.body.message, /\/etc\/config\/wireless/) != null);
			t.assert_deep_equal(conn._state.uci_ops, []);
		});

		t.it(sprintf("%s: a PUT and a PATCH answer 503 config_missing", c[0].type), () => {
			let conn = ubus.stub({ uci: {}, missing_packages: [ "wireless" ] });
			let h = handler.make(c[0], { tx });
			for (let r in [ h.replace(conn, ctx, "radio0", c[1]), h.patch(conn, ctx, "radio0", c[1]) ])
				t.assert_deep_equal([ r.status, r.body.code ], [ 503, "config_missing" ]);
		});

		// The transaction refuses a missing file before any write, and it refused a DELETE too, so a
		// client that reads a 404 on DELETE as already gone, as a Terraform destroy does after the
		// package was removed, failed on a 503. That package usually took its init script along.
		t.it(sprintf("%s: a DELETE answers 404, because no section can exist", c[0].type), () => {
			let conn = ubus.stub({ uci: {}, missing_packages: [ "wireless" ] });
			let r = handler.make(c[0], { tx: { ...tx, check_services: () => "init script /etc/init.d/network not found" } })
			               .remove(conn, ctx, "radio0");
			t.assert_deep_equal([ r.status, r.body.code ], [ 404, "not_found" ]);
			t.assert_deep_equal(conn._state.uci_ops, []);
		});
	}
});

t.describe('wireless.devices', () => {
	t.it('contract', () => {
		t.assert_equal(widev.package, "wireless");
		t.assert_equal(widev.type, "wifi-device");
	});

	t.it('validate requires type', () => {
		let errs = widev.validate({}, null);
		let te = filter(errs, function(e) { return e.field == "type"; });
		t.assert_equal(te[0].code, 'required');
	});

	t.it('validate rejects unknown band', () => {
		let errs = widev.validate({ type: 'mac80211', band: 'fictional' }, null);
		let be = filter(errs, function(e) { return e.field == "band"; });
		t.assert_equal(be[0].code, 'not_in_enum');
	});

	t.it('fromUci coerces empty country to null (stock x86 ships country="")', () => {
		let r = widev.fromUci({ '.name': 'radio0', '.anonymous': false, '.type': 'wifi-device',
		                        type: 'mac80211', band: '2g', country: '' });
		t.assert_equal(r.country, null);
	});

	t.it('schema accepts "00" world regulatory domain (stock 6g default)', () => {
		let errs = full_validate(widev, { type: 'mac80211', band: '6g', country: '00' }, null);
		let ce = filter(errs, function(e) { return e.field == "country"; });
		t.assert_equal(length(ce), 0);
	});
});

t.describe('wireless.interfaces', () => {
	t.it('contract', () => {
		t.assert_equal(wiface.package, "wireless");
		t.assert_equal(wiface.type, "wifi-iface");
	});

	t.it('fromUci masks the key but reports has_key', () => {
		let r = wiface.fromUci({ '.name': 'cfg9', '.anonymous': true, '.type': 'wifi-iface',
		                         device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'secretpw' });
		t.assert_equal(r.key, null);
		t.assert_true(r.has_key);
	});

	t.it('toUci writes the key when supplied', () => {
		let u = wiface.toUci({ device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'secretpw' });
		t.assert_equal(u.key, 'secretpw');
	});

	t.it('validate requires device', () => {
		let errs = wiface.validate({}, null);
		let de = filter(errs, function(e) { return e.field == "device"; });
		t.assert_equal(de[0].code, 'required');
	});

	t.it('validate requires key for psk2 encryption', () => {
		let errs = wiface.validate({ device: 'radio0', encryption: 'psk2' }, null);
		let ke = filter(errs, function(e) { return e.field == "key"; });
		t.assert_equal(ke[0].code, 'required');
	});

	t.it('validate accepts open encryption without a key', () => {
		let errs = wiface.validate({ device: 'radio0', ssid: 'open', encryption: 'none' }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('validate accepts owe encryption without a key (keyless; stock 6g default)', () => {
		let errs = full_validate(wiface, { device: 'radio0', ssid: 'mesh6', encryption: 'owe' }, null);
		let ke = filter(errs, function(e) { return e.field == "key"; });
		let ee = filter(errs, function(e) { return e.field == "encryption"; });
		t.assert_equal(length(ke), 0);
		t.assert_equal(length(ee), 0);
	});

	// The carry-forward lives in the handler, keyed on writeOnly, so it is
	// asserted through a real PATCH rather than against a resource hook.
	function wiface_handler() {
		return handler.make(wiface, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
	}
	function seeded_wiface() {
		return ubus.stub({ uci: { wireless: {
			w1: { '.type': 'wifi-iface', '.anonymous': false,
			      device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'secretpw' },
		} } });
	}

	t.it('PATCH that omits the masked key carries the stored one forward', () => {
		let c = seeded_wiface();
		let r = wiface_handler().patch(c, { request_id: "01hx0000000000000000000000" },
		                               'w1', { ssid: 'newssid' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.ssid, 'newssid');
		t.assert_equal(c._state.uci.wireless.w1.key, 'secretpw');
	});

	t.it('PATCH that supplies a key overrides the stored one', () => {
		let c = seeded_wiface();
		let r = wiface_handler().patch(c, { request_id: "01hx0000000000000000000000" },
		                               'w1', { key: 'newsecret' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.key, 'newsecret');
	});
});

// A PUT deletes every option the resource does not model, so before 3.2.0 a PUT of the read
// deleted the radio's path, which left wifi-scripts without a phy to bring up, and the SSID's
// 802.11r options. The sections are the ones a real access point stores (#238).
t.describe('wireless PUT of the read keeps what LuCI and wifi config store', () => {
	let tx = {
		acquire: function() { return {}; }, release: function() {},
		reload: function() { return null; }, check_services: function() { return null; },
	};
	function seeded() {
		return ubus.stub({ uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211',
			          path: '1e140000.pcie/pci0000:00/0000:00:01.0/0000:02:00.0', channel: '1',
			          band: '2g', htmode: 'HT40', cell_density: '0', legacy_rates: '1' },
			radio1: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211',
			          macaddr: '02:00:00:00:00:01', band: '5g' },
			default_radio0: { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0',
			                  network: 'lan', mode: 'ap', ssid: 'home', encryption: 'psk2+ccmp',
			                  key: 'correcthorse', ieee80211r: '1', ft_over_ds: '0',
			                  ft_psk_generate_local: '1', mobility_domain: '4f57' },
			ft_kh: { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0',
			          mode: 'ap', ssid: 'corp', encryption: 'psk2', key: 'correcthorse',
			          ieee80211r: '1', ft_psk_generate_local: '0', nasid: 'ap1',
			          reassociation_deadline: '20000', r0_key_lifetime: '10000',
			          r1_key_holder: '02aabbccddee', pmk_r1_push: '1',
			          r0kh: [ 'ff:ff:ff:ff:ff:ff,*,00112233445566778899aabbccddeeff' ],
			          r1kh: [ '00:00:00:00:00:00,00:00:00:00:00:00,00112233445566778899aabbccddeeff' ] },
		} } });
	}
	function put_read(mod, id, change) {
		let c = seeded();
		let h = handler.make(mod, { tx });
		let body = h.get_one(c, { request_id: "01hx0000000000000000000000" }, id).body;
		for (let k in [ 'id', 'managed', 'runtime', 'has_key' ]) delete body[k];
		for (let k, v in change) body[k] = v;
		let r = h.replace(c, { request_id: "01hx0000000000000000000000" }, id, body);
		t.assert_equal(r.status, 200);
		return c._state.uci.wireless[id];
	}

	t.it('a radio bound only by macaddr keeps it', () => {
		t.assert_equal(put_read(widev, 'radio1', { channel: 36 }).macaddr, '02:00:00:00:00:01');
	});

	// Half of the group used to be worse than none: a PUT kept 802.11r on and dropped the key
	// holders, so wifi-scripts derived ones that the other access points do not share.
	t.it('an SSID keeps the whole 802.11r group, the key holder lists included', () => {
		let s = put_read(wiface, 'ft_kh', { ssid: 'corp2' });
		for (let k, v in { nasid: 'ap1', reassociation_deadline: '20000', r0_key_lifetime: '10000',
		                   r1_key_holder: '02aabbccddee', pmk_r1_push: '1' })
			t.assert_equal(s[k], v);
		t.assert_deep_equal(s.r0kh, [ 'ff:ff:ff:ff:ff:ff,*,00112233445566778899aabbccddeeff' ]);
		t.assert_deep_equal(s.r1kh, [ '00:00:00:00:00:00,00:00:00:00:00:00,00112233445566778899aabbccddeeff' ]);
	});

	t.it('a read reports the key holder lists without their keys', () => {
		let body = handler.make(wiface, { tx }).get_one(seeded(), { request_id: "01hx0000000000000000000000" }, 'ft_kh').body;
		t.assert_equal(body.has_r0kh, true);
		t.assert_equal(body.has_r1kh, true);
		t.assert_false(exists(body, 'r0kh') || exists(body, 'r1kh'));
	});

	t.it('a radio keeps path, cell_density and legacy_rates', () => {
		let s = put_read(widev, 'radio0', { channel: 6 });
		t.assert_equal(s.channel, '6');
		t.assert_equal(s.path, '1e140000.pcie/pci0000:00/0000:00:01.0/0000:02:00.0');
		t.assert_equal(s.cell_density, '0');
		t.assert_equal(s.legacy_rates, '1');
	});

	t.it('an SSID keeps a forced cipher and its 802.11r options', () => {
		let s = put_read(wiface, 'default_radio0', { ssid: 'home2' });
		t.assert_equal(s.ssid, 'home2');
		t.assert_equal(s.encryption, 'psk2+ccmp');
		t.assert_equal(s.key, 'correcthorse');
		t.assert_equal(s.ieee80211r, '1');
		t.assert_equal(s.ft_over_ds, '0');
		t.assert_equal(s.ft_psk_generate_local, '1');
		t.assert_equal(s.mobility_domain, '4f57');
		t.assert_equal(s.device, 'radio0');
		t.assert_equal(s.network, 'lan');
	});
});

t.describe('wireless.devices radio binding and rates', () => {
	t.it('fromUci reads phy and radio, as wifi config writes them on a multi-radio phy', () => {
		let r = widev.fromUci({ '.name': 'radio1', '.anonymous': false, '.type': 'wifi-device',
		                        type: 'mac80211', phy: 'mt7996', radio: '1', band: '5g' });
		t.assert_equal(r.phy, 'mt7996');
		t.assert_equal(r.radio, 1);
		t.assert_equal(r.path, null);
	});

	t.it('fromUci reads unset rate options as the wifi-scripts defaults', () => {
		let r = widev.fromUci({ '.name': 'radio0', '.anonymous': false, '.type': 'wifi-device',
		                        type: 'mac80211' });
		t.assert_equal(r.cell_density, 0);
		t.assert_equal(r.legacy_rates, false);
	});

	t.it('schema refuses a cell_density above 3', () => {
		let errs = full_validate(widev, { type: 'mac80211', cell_density: 4 }, null);
		t.assert_deep_equal(map(filter(errs, (e) => e.field == 'cell_density'), (e) => e.code),
		                    [ 'out_of_range' ]);
	});
});

t.describe('wireless.interfaces encryption with a forced cipher', () => {
	t.it('accepts the suffixes LuCI writes and the aes spellings wifi-scripts reads', () => {
		for (let e in [ 'psk2+ccmp', 'psk-mixed+tkip+ccmp', 'sae+gcmp256', 'wpa2+ccmp256', 'psk2+aes' ]) {
			let errs = full_validate(wiface, { device: 'radio0', encryption: e, key: 'correcthorse' }, null);
			t.assert_equal(length(errs), 0);
		}
	});

	t.it('requires a key with a forced cipher, as without one', () => {
		let errs = full_validate(wiface, { device: 'radio0', encryption: 'psk2+ccmp' }, null);
		t.assert_deep_equal(map(filter(errs, (e) => e.field == 'key'), (e) => e.code), [ 'required' ]);
	});

	t.it('refuses a cipher on a mode LuCI offers none for, and an unknown cipher', () => {
		for (let e in [ 'owe+ccmp', 'none+ccmp', 'psk2+ccmp+tkip+aes', 'psk2+des' ]) {
			let errs = full_validate(wiface, { device: 'radio0', encryption: e, key: 'correcthorse' }, null);
			t.assert_deep_equal(uniq(map(filter(errs, (e) => e.field == 'encryption'), (e) => e.code)),
			                    [ 'not_in_enum' ]);
		}
	});
});

t.describe('wireless.interfaces 802.11r', () => {
	t.it('fromUci reads an unset ft_psk_generate_local as null, since its default depends on encryption', () => {
		let r = wiface.fromUci({ '.name': 'w1', '.anonymous': false, device: 'radio0',
		                         encryption: 'psk2', key: 'x', ieee80211r: '1' }, null);
		t.assert_equal(r.ieee80211r, true);
		t.assert_equal(r.ft_over_ds, false);
		t.assert_equal(r.ft_psk_generate_local, null);
		t.assert_equal(r.mobility_domain, null);
	});

	// parse_bool reads `yes` as null, and validate.uc turns null into false, so wifi-scripts does
	// not pick ft_psk_generate_local from the encryption and reads the key holder lists.
	t.it('fromUci reads the booleans as wifi-scripts takes them', () => {
		let r = wiface.fromUci({ '.name': 'w1', '.anonymous': false, device: 'radio0',
		                         ieee80211r: 'yes', ft_psk_generate_local: 'on' }, null);
		t.assert_equal(r.ieee80211r, false);
		t.assert_equal(r.ft_psk_generate_local, false);
		t.assert_equal(wiface.fromUci({ '.name': 'w1', '.anonymous': false, ft_psk_generate_local: [ '1' ] }, null)
		                     .ft_psk_generate_local, false);
	});

	t.it('schema refuses a mobility_domain that is not 4 hex digits', () => {
		let errs = full_validate(wiface, { device: 'radio0', mobility_domain: '4f5' }, null);
		t.assert_deep_equal(map(filter(errs, (e) => e.field == 'mobility_domain'), (e) => e.code),
		                    [ 'invalid_format' ]);
	});
});

// has_key was set only when a key existed, so the member was absent rather than false
// while the published schema declares a non-nullable boolean: a keyless section violated
// the spec the server ships. An empty key also reported true, claiming a key that is not
// there.
t.describe('wireless.interfaces has_key is always present and honest', () => {
	let wiface = loadfile('src/resources/wireless.interfaces.uc')();
	function has_key_of(key) {
		let s = { '.name': 'w1', '.anonymous': false, device: 'radio0', ssid: 'x' };
		if (key != null) s.key = key;
		return wiface.fromUci(s, null).has_key;
	}

	t.it('reports false rather than absent when no key is set', () => {
		t.assert_equal(has_key_of(null), false);
	});

	// uci does not store an empty option value, so this is unreachable through uci
	// (verified on a device, by `uci set key=""` and by hand-editing the config file:
	// the section arrives with no key member at all). Kept because every sibling flag
	// spells the check this way, and a reader comparing the five should not find one
	// subtly different.
	t.it('treats an empty key as no key', () => {
		t.assert_equal(has_key_of(""), false);
	});

	t.it('still reports true for a real key', () => {
		t.assert_equal(has_key_of("correcthorse"), true);
	});

	// The spec promises a boolean, so the read must satisfy its own published schema.
	t.it('satisfies the published non-nullable boolean schema', () => {
		let handler = require('handler');
		for (let k in [null, "", "pw"]) {
			let s = { '.name': 'w1', '.anonymous': false, device: 'radio0', ssid: 'x' };
			if (k != null) s.key = k;
			let view = wiface.fromUci(s, null);
			t.assert_equal(type(view.has_key), "bool");
			t.assert_equal(length(handler.check_schema_types(wiface.schema_properties,
			                                                 { has_key: view.has_key })), 0);
		}
	});
});

// wifi-scripts writes key, nasid, the 802.11r options and the key holder lists into the daemon's
// config without escaping, so a newline in one added a directive, and hostapd refuses its whole
// config for one bad key holder entry. The daemons also refuse or misread other forms of these
// values, of ssid and of reassociation_deadline.
t.describe('wireless.interfaces values that reach the daemons', () => {
	const H32 = '00112233445566778899aabbccddeeff';
	const H64 = H32 + H32;
	// 802.11r with key holders, as wifi-scripts runs it: an AP from WPA2 up, the lists in use.
	const FT = { mode: 'ap', encryption: 'sae', key: 'correcthorse', ieee80211r: true, ft_psk_generate_local: false };
	function bytes(n) {
		let s = '';
		for (let i = 0; i < n; i++) s += 'a';
		return s;
	}
	function errs(body, field) {
		return filter(full_validate(wiface, { device: 'radio0', ...body }, null), (e) => e.field == field);
	}
	function codes(body, field) {
		return map(errs(body, field), (e) => e.code);
	}
	function live(body, field) {
		return map(filter(wiface.validate_new(body), (e) => e.field == field), (e) => e.live);
	}

	// Another writer, such as LuCI, can switch the mode or the encryption later, so the value is
	// refused whatever reads it now. Only a newline ends a line in the daemons' config readers.
	t.it('refuses a newline in a key, nasid or key holder entry that a write sends', () => {
		// The schema check and validate_new() both refuse a newline, and a 422 keeps only the second.
		for (let b in [ { encryption: 'psk2' }, { encryption: 'wpa2' }, { mode: 'sta', encryption: 'psk2' },
		                { mode: 'mesh', encryption: 'sae' }, { encryption: 'none' } ])
			t.assert_deep_equal(codes({ ...b, key: 'abcdefgh\nssid2="x"' }, 'key'),
			                    [ 'invalid_format', 'invalid_format' ], b);
		t.assert_deep_equal(codes({ nasid: 'ap1\nssid2="x"' }, 'nasid'),
		                    [ 'invalid_format', 'invalid_format' ]);
		// A carriage return is refused too now: LINE_RE used to accept it, ONE_LINE_RE did not.
		t.assert_deep_equal(codes({ encryption: 'psk2', key: 'correct\thorse\r' }, 'key'),
		                    [ 'invalid_format' ]);
		t.assert_deep_equal(codes({ nasid: 'ap1\t' }, 'nasid'), []);
		for (let f in [ 'r0kh', 'r1kh' ])
			t.assert_deep_equal(codes({ [f]: [ 'ff:ff:ff:ff:ff:ff,*,' + H64 + '\nssid2="x"' ] }, f + '[0]'),
			                    [ 'invalid_format', 'invalid_format' ], f);
	});

	// hostapd takes the rest of a line longer than 4095 bytes as a directive.
	t.it('caps nasid at 1024 bytes, and at 48 with fast transition', () => {
		t.assert_deep_equal(codes({ nasid: bytes(1024) }, 'nasid'), []);
		t.assert_deep_equal(codes({ nasid: bytes(1025) }, 'nasid'), [ 'out_of_range' ]);
		t.assert_deep_equal(codes({ nasid: 'é' + bytes(1023) }, 'nasid'), [ 'out_of_range' ]);
		// The schema check and validate_new() both refuse the newline, and a 422 keeps only the second.
		t.assert_deep_equal(codes({ nasid: bytes(1025) + '\n' }, 'nasid'),
		                    [ 'invalid_format', 'out_of_range', 'invalid_format' ]);
		for (let enc in [ 'psk2', 'sae', 'wpa2' ]) {
			let ft = { mode: 'ap', encryption: enc, key: 'correcthorse', ieee80211r: true };
			t.assert_deep_equal(codes({ ...ft, nasid: bytes(48) }, 'nasid'), [], enc);
			t.assert_deep_equal(codes({ ...ft, nasid: bytes(49) }, 'nasid'), [ 'out_of_range' ], enc);
			t.assert_deep_equal(codes({ ...ft, nasid: 'é' + bytes(47) }, 'nasid'), [ 'out_of_range' ], enc);
		}
		// A create without a mode stores none (the read answers null, #307), and is still
		// validated as an AP, as before.
		t.assert_deep_equal(codes({ encryption: 'sae', key: 'correcthorse', ieee80211r: true, nasid: bytes(49) }, 'nasid'),
		                    [ 'out_of_range' ]);
		// No fast transition: WPA1, owe, or a station.
		for (let b in [ { mode: 'ap', encryption: 'psk', key: 'correcthorse' }, { mode: 'ap', encryption: 'owe' },
		                { mode: 'sta', encryption: 'psk2', key: 'correcthorse' } ])
			t.assert_deep_equal(codes({ ...b, ieee80211r: true, nasid: bytes(60) }, 'nasid'), [], b);
	});

	t.it('takes every key holder entry that hostapd parses, wifi-scripts defaults included', () => {
		for (let e in [ 'ff:ff:ff:ff:ff:ff,*,' + H32, '02:00:00:00:00:01,ap-1.example.com,' + H64,
		                '02:00:00:00:00:01,' + bytes(47) + ',' + H64, '02:00:00:00:00:01,,' + H64,
		                '02:00:00:00:00:01,ap1,' + H64 + 'anything after the key' ])
			t.assert_deep_equal(codes({ ...FT, r0kh: [ e ] }, 'r0kh[0]'), [], e);
		for (let e in [ '00:00:00:00:00:00,00:00:00:00:00:00,' + H32,
		                '02:00:00:00:00:01,02:00:00:00:00:02,' + H64 ])
			t.assert_deep_equal(codes({ ...FT, r1kh: [ e ] }, 'r1kh[0]'), [], e);
		// hostapd's own form, with spaces, which wifi-scripts passes on as it is.
		t.assert_deep_equal(codes({ ...FT, r0kh: [ '02:00:00:00:00:01 ap1 ' + H64 ] }, 'r0kh[0]'), []);
		t.assert_deep_equal(codes({ ...FT, r1kh: [ '02:00:00:00:00:01 02:00:00:00:00:02 ' + H64 ] }, 'r1kh[0]'), []);
	});

	// netifd splits a list that uci holds as an option on every whitespace, a newline included, and
	// does not trim it.
	t.it('reads a key holder list held as an option as netifd splits it', () => {
		let e = 'ff:ff:ff:ff:ff:ff,*,' + H32;
		t.assert_deep_equal(codes({ ...FT, r0kh: e + '\n' + e }, 'r0kh[0]'), []);
		t.assert_deep_equal(codes({ ...FT, r0kh: ' ' + e }, 'r0kh[0]'), [ 'invalid_format' ]);
	});

	t.it('refuses a key holder entry that hostapd refuses, without naming the entry', () => {
		let cases = [
			[ 'r0kh', '02:00:00:00:00:01,ap1,secret' ],
			[ 'r0kh', '02:00:00:00:00:01,ap1' ],
			[ 'r0kh', '02:00:00:00:00:01,' + bytes(48) + ',' + H64 ],
			[ 'r0kh', '02:00:00:00:00:01,ap 1,' + H64 ],
			[ 'r0kh', '02:00:00:00:00:01,ap,1,' + H64 ],
			[ 'r0kh', '0200.0000.0001,ap1,' + H64 ],
			[ 'r0kh', '02:00:00:00:00:01,ap1,' + substr(H32, 1) ],
			[ 'r1kh', '02:00:00:00:00:01,ap1,' + H64 ],
		];
		let valid = { r0kh: 'ff:ff:ff:ff:ff:ff,*,' + H32, r1kh: '00:00:00:00:00:00,00:00:00:00:00:00,' + H32 };
		for (let c in cases) {
			let errs = filter(full_validate(wiface, { device: 'radio0', ...FT, [c[0]]: [ valid[c[0]], c[1] ] }, null),
			                  (e) => index(e.field, c[0]) == 0);
			t.assert_deep_equal(map(errs, (e) => [ e.field, e.code ]), [ [ c[0] + '[1]', 'invalid_format' ] ], c[1]);
			t.assert_equal(index(errs[0].message, c[1]), -1);
		}
	});

	let tx = {
		acquire: function() { return {}; }, release: function() {},
		reload: function() { return null; }, check_services: function() { return null; },
	};
	function stored(extra) {
		return ubus.stub({ uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211' },
			w1: { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0', mode: 'ap',
			      ssid: 'home', encryption: 'psk2', key: 'correcthorse', ...extra },
		} } });
	}
	function h() { return handler.make(wiface, { tx }); }
	const CTX = { request_id: "01hx0000000000000000000000" };
	function read_back(c) {
		let body = h().get_one(c, CTX, 'w1').body;
		for (let k in [ 'id', 'managed', 'runtime', 'has_key', 'has_r0kh', 'has_r1kh' ]) delete body[k];
		return body;
	}

	t.it('a PATCH with an injected key answers 422 and leaves uci alone', () => {
		let c = stored({});
		t.assert_equal(h().patch(c, CTX, 'w1', { key: 'abcdefgh\nssid2="x"' }).status, 422);
		t.assert_equal(c._state.uci.wireless.w1.key, 'correcthorse');
	});

	// The rules see the SSID as if it were enabled, so a write to a disabled SSID that makes a stored
	// value break adds an error, and LuCI cannot enable it into a config that hostapd refuses.
	t.it('a write to a disabled SSID that makes a stored value break the config is refused', () => {
		let c = stored({ disabled: '1', encryption: 'psk', ieee80211r: '1', nasid: bytes(60) });
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2' }).status, 200);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { encryption: 'sae' }).body.errors, (e) => e.field), [ 'nasid' ]);
		c = stored({ disabled: '1', ieee80211r: '1', r0kh: [ 'bad' ] });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ft_psk_generate_local: false }).body.errors, (e) => e.field),
		                    [ 'r0kh[0]' ]);
	});

	// v4 (#308): LuCI's model, a stored ssid with a single quote blocks every write of the
	// section in a shell mode, not only the ones that enable it or move it there.
	t.it('a stored ssid with a single quote blocks every write while it is stored', () => {
		let c = stored({ mode: 'monitor', ssid: "Bob's" });
		t.assert_equal(length(h().sweep(c)), 1);
		let r = h().patch(c, CTX, 'w1', { ssid: "Bob's" });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'ssid', 'invalid_format' ] ]);
		t.assert_equal(h().patch(c, CTX, 'w1', { disabled: true }).status, 422);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { disabled: false }).body.errors, (e) => e.field), [ 'ssid' ]);
		c = stored({ ssid: "Bob's" });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { mode: 'mesh' }).body.errors, (e) => e.field), [ 'ssid' ]);
		t.assert_equal(c._state.uci.wireless.w1.mode, 'ap');
		c = stored({ mode: 'monitor', ssid: [ 'home', "Bob's" ], disabled: '1' });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { disabled: false }).body.errors, (e) => e.field), [ 'ssid' ]);
	});

	// LuCI's Enable writes only disabled=0, so a value stored on a disabled SSID becomes live later.
	t.it('a write to a disabled SSID still refuses an injection that it sends', () => {
		let c = stored({ disabled: '1' });
		t.assert_equal(h().patch(c, CTX, 'w1', { key: 'abcdefgh\nssid2="x"' }).status, 422);
		t.assert_equal(h().patch(c, CTX, 'w1', { nasid: bytes(1025) }).status, 422);
		t.assert_equal(h().patch(c, CTX, 'w1', { r0kh: [ 'ff:ff:ff:ff:ff:ff,*,' + H32 + '\nx=1' ] }).status, 422);
		// hostapd does not read the lists without fast transition, so their grammar waits for it.
		t.assert_equal(h().patch(c, CTX, 'w1', { r0kh: [ 'bad' ] }).status, 200);
	});

	// v4 (#308): LuCI's model, a stored injection blocks every write of the section, not only
	// the one that enables it. The sweep lists it whether it is enabled or not.
	t.it('a stored injection is listed by the sweep and blocks every write of the section', () => {
		for (let p in [ [ { key: 'abcdefgh\nssid2="x"' }, 'key' ], [ { nasid: 'ap1\nx=1' }, 'nasid' ],
		                [ { encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0',
		                    r1kh: [ '00:00:00:00:00:00,00:00:00:00:00:00,' + H32 + '\nx=1' ] }, 'r1kh[0]' ] ]) {
			let c = stored(p[0]);
			t.assert_equal(length(h().sweep(c)), 1);
			let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
			t.assert_equal(r.status, 422, r.body);
			t.assert_deep_equal(map(r.body.errors, (e) => e.field), [ p[1] ]);
			t.assert_equal(h().patch(c, CTX, 'w1', { disabled: true }).status, 422);
			t.assert_equal(length(h().sweep(c)), 1);
			t.assert_equal(h().patch(c, CTX, 'w1', { disabled: false }).status, 422);
		}
	});

	t.it('a 422 lists every problem of a field, and enabling checks a stored entry that hostapd cannot parse', () => {
		let c = stored({ encryption: 'sae', ieee80211r: '1' });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { nasid: bytes(1100) }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'nasid', 'out_of_range' ], [ 'nasid', 'out_of_range' ] ]);
		c = stored({ disabled: '1', encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0', r0kh: [ 'bad' ] });
		let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field), [ 'r0kh[0]' ]);
		t.assert_equal(h().patch(c, CTX, 'w1', { disabled: false }).status, 422);
	});

	// A value that the daemon does not read yet still blocks every write of the section while
	// it is stored (v4, #308), and a write that makes it live is refused as before: by changing
	// the encryption, the mode, or turning the key holder lists on.
	t.it('a write that makes a stored injection live is refused, and so is any other while it is stored', () => {
		let c = stored({ encryption: 'none', key: 'abcdefgh\nssid2="x"' });
		let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field), [ 'key' ]);
		t.assert_equal(h().patch(c, CTX, 'w1', { encryption: 'psk2' }).status, 422);
		c = stored({ mode: 'sta', nasid: 'ap1\nx=1' });
		t.assert_equal(h().patch(c, CTX, 'w1', { mode: 'ap' }).status, 422);
		c = stored({ encryption: 'sae', r0kh: [ 'ff:ff:ff:ff:ff:ff,*,' + H32 + '\nssid2="x"' ] });
		t.assert_equal(h().patch(c, CTX, 'w1', { ieee80211r: true }).status, 422);
	});

	// wifi-scripts writes mobility_domain with fast roaming on, and r1_key_holder with the key
	// holder lists too. v4 (#308): the stored newline blocks every write while it is stored.
	t.it('a stored newline in an 802.11r option is refused once hostapd reads it, and before too', () => {
		let c = stored({ encryption: 'sae', mobility_domain: 'abcd\nssid2="x"' });
		let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_equal(r.body.errors[0].field, 'mobility_domain');
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ieee80211r: true }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'mobility_domain', 'invalid_format' ], [ 'mobility_domain', 'invalid_format' ] ]);
		c = stored({ ieee80211r: '1', r1_key_holder: bytes(1025) });
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2' }).status, 422);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ft_psk_generate_local: false }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'r1_key_holder', 'out_of_range' ], [ 'r1_key_holder', 'invalid_format' ] ]);
	});

	// ap.uc writes mobility_domain as erp_domain on an EAP SSID with fils, which uapi does not model.
	t.it('a stored newline in mobility_domain blocks every write of an EAP access point without 802.11r', () => {
		let c = stored({ disabled: '1', encryption: 'wpa2', mobility_domain: 'abcd\nssid2="x"' });
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2' }).status, 422);
		t.assert_equal(h().patch(c, CTX, 'w1', { disabled: false }).status, 422);
	});

	// erp_domain takes any domain, so only the mobility domain of 802.11r needs 4 hex digits.
	// v4 (#308): the stored other form blocks every write meanwhile, and the sweep still
	// reports it as not live without 802.11r.
	t.it('a stored mobility_domain in another form blocks every write of an EAP access point', () => {
		let c = stored({ disabled: '1', encryption: 'wpa2', auth_server: '192.0.2.9', mobility_domain: 'xyz' });
		let r = h().patch(c, CTX, 'w1', { disabled: false });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'mobility_domain', 'invalid_format' ] ]);
		t.assert_deep_equal(map(h().sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]),
		                    [ [ 'mobility_domain', 'invalid_format', false ] ]);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ieee80211r: true }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'mobility_domain', 'invalid_format' ] ]);
	});

	// wifi-scripts joins the entries of a list that uci holds for a text option with spaces.
	t.it('a text option that uci holds as a list is checked as its joined entries', () => {
		let c = stored({ disabled: '1', nasid: [ 'ap1', 'x\nssid2="x"' ] });
		t.assert_equal(length(h().sweep(c)), 1);
		let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field), [ 'nasid' ]);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { disabled: false }).body.errors, (e) => e.field), [ 'nasid' ]);
		t.assert_deep_equal(map(h().sweep(c)[0].errors, (e) => [ e.field, e.live ]), [ [ 'nasid', false ] ]);
		let eight = [ 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'x\nssid2="x"' ];
		t.assert_deep_equal(map(h().patch(stored({ disabled: '1', key: eight }), CTX, 'w1', { disabled: false }).body.errors,
		                        (e) => [ e.field, e.code ]), [ [ 'key', 'invalid_format' ] ]);
		t.assert_equal(h().patch(stored({ disabled: '1', mode: 'sta', key: eight }), CTX, 'w1', { disabled: false }).status, 200);
		// ap.uc counts two entries, and stops the setup for that length before it writes a line.
		t.assert_deep_equal(map(h().patch(stored({ disabled: '1', key: [ 'abcdefgh', 'x\ny' ] }), CTX, 'w1', { disabled: false }).body.errors,
		                        (e) => [ e.field, e.code ]), [ [ 'key', 'out_of_range' ] ]);
	});

	// The lists are never read back, so a PUT carries the stored ones. hostapd reads them only with
	// fast transition and ft_psk_generate_local off.
	t.it('a stored key holder entry is checked only while hostapd reads the lists', () => {
		let c = stored({ r0kh: [ '02:00:00:00:00:01,ap 1,secret' ] });
		t.assert_equal(h().replace(c, CTX, 'w1', { device: 'radio0', mode: 'ap', ssid: 'home2', encryption: 'psk2' }).status, 200);
		t.assert_deep_equal(c._state.uci.wireless.w1.r0kh, [ '02:00:00:00:00:01,ap 1,secret' ]);
		t.assert_equal(h().patch(c, CTX, 'w1', { ieee80211r: true }).status, 200);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ft_psk_generate_local: false }).body.errors, (e) => e.field),
		                    [ 'r0kh[0]' ]);
		c = stored({ mode: 'sta', encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0', r0kh: [ 'bad' ] });
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2' }).status, 200);
		t.assert_equal(h().patch(c, CTX, 'w1', { mode: 'ap' }).status, 422);
	});

	// netifd reads a list held as an option as its words, so a PATCH that sends those words as a
	// list leaves the value as it is, and v4 (#308) still refuses the write for the stored
	// entry that the words hold.
	t.it('a list with the words of a stored option is the same value, and is refused all the same', () => {
		let c = stored({ encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0', r0kh: 'ff:ff:ff:ff:ff:ff,*,' + H32 + ' bad' });
		let r = h().patch(c, CTX, 'w1', { r0kh: [ 'ff:ff:ff:ff:ff:ff,*,' + H32, 'bad' ] });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'r0kh[1]', 'invalid_format' ] ]);
	});

	// wifi-scripts writes each entry as a line, so joining two entries changes what hostapd reads:
	// here the injected line, and the entry that kept hostapd from loading the config is gone.
	t.it('two lists with the same words in other entries are not the same value', () => {
		let inj = 'ff:ff:ff:ff:ff:ff,*,' + H32 + '\nwpa_passphrase=aaaaaaaa';
		let c = stored({ encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0', r0kh: [ inj, 'bbbbbbbb' ] });
		t.assert_equal(h().patch(c, CTX, 'w1', { r0kh: [ inj + ' bbbbbbbb' ] }).status, 422);
	});

	// v4 (#308): LuCI's model, a stored error blocks every write of the section, whichever
	// field the write names.
	t.it('a write is refused for a stored error that it leaves as it is', () => {
		let c = stored({ encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0', r0kh: [ 'bad' ] });
		let r = h().patch(c, CTX, 'w1', { r1kh: [ '00:00:00:00:00:00,00:00:00:00:00:00,' + H32 ] });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'r0kh[0]', 'invalid_format' ] ]);
		c = stored({ encryption: 'sae', ieee80211r: '1', nasid: bytes(49) });
		let rep = h().replace(c, CTX, 'w1', { device: 'radio0', ssid: 'home', encryption: 'sae', ieee80211r: true,
		                                       nasid: bytes(49), disabled: true });
		t.assert_equal(rep.status, 422, rep.body);
		t.assert_deep_equal(map(rep.body.errors, (e) => [ e.field, e.code ]), [ [ 'nasid', 'out_of_range' ] ]);
	});

	// An error that the field already had is refused along with the one the write adds, so
	// swapping one injection for another is refused, and one error cannot hide another.
	t.it('a write that changes a field with an error, or adds a second error to it, is refused', () => {
		let c = stored({ key: 'abcdefgh\nfoo=1' });
		t.assert_equal(h().patch(c, CTX, 'w1', { key: 'abcdefgh\nssid2="evil"' }).status, 422);
		c = stored({ disabled: '1', nasid: 'ap1\nx=1' });
		t.assert_equal(h().patch(c, CTX, 'w1', { nasid: 'ap1\nssid2="evil"' }).status, 422);
		c = stored({ encryption: 'sae', nasid: bytes(60) + '\nx=1' });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { ieee80211r: true }).body.errors, (e) => e.code),
		                    [ 'invalid_format', 'out_of_range' ]);
		c = stored({ encryption: 'sae', ieee80211r: '1', ft_psk_generate_local: '0',
		             r0kh: [ 'ff:ff:ff:ff:ff:ff,*,' + H32, 'bad' ], r1kh: [ '00:00:00:00:00:00,00:00:00:00:00:00,' + H32 ] });
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2' }).status, 422);
		t.assert_equal(h().patch(c, CTX, 'w1', { r0kh: [ 'bad', 'ff:ff:ff:ff:ff:ff,*,' + H32 ] }).status, 422);
	});

	// v4 (#308): the long stored nasid blocks every write of the section, not only the ones
	// that turn fast transition on.
	t.it('a long stored nasid blocks every write of the section', () => {
		let c = stored({ ieee80211r: '1', nasid: bytes(49) });
		let r = h().patch(c, CTX, 'w1', { ssid: 'home2' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'nasid', 'out_of_range' ] ]);
		t.assert_equal(length(h().sweep(c)), 1);
		let body = read_back(c);
		body.disabled = true;
		t.assert_equal(h().replace(c, CTX, 'w1', body).status, 422);
		t.assert_equal(c._state.uci.wireless.w1.nasid, bytes(49));
		t.assert_equal(h().patch(c, CTX, 'w1', { disabled: false }).status, 422);
	});

	// wifi-scripts sets up nothing for a section with no mode, so the read reports null (#307).
	t.it('a create or a PUT that sends no mode stores no mode, and reads null', () => {
		let c = ubus.stub({ uci: { wireless: {} } });
		t.assert_equal(h().create(c, CTX, { id: 'w2', device: 'radio0', ssid: 'home', encryption: 'none' }).status, 200);
		t.assert_equal(c._state.uci.wireless.w2.mode, null);
		t.assert_equal(h().get_one(c, CTX, 'w2').body.mode, null);
		c = stored({ mode: 'sta' });
		t.assert_equal(h().replace(c, CTX, 'w1', { device: 'radio0', ssid: 'home', encryption: 'psk2' }).status, 200);
		t.assert_equal(c._state.uci.wireless.w1.mode, null);
	});

	// v4 (#307): a null mode removes the option; the section then sets up nothing.
	t.it('a write that sends mode as null answers 200 and removes the stored mode', () => {
		let c = stored({ mode: 'sta' });
		let put = { ...read_back(c), mode: null };
		let jp = { ...CTX, json_patch: true };
		for (let w in [ [ 'merge PATCH', () => h().patch(c, CTX, 'w1', { mode: null }) ],
		                [ 'PUT', () => h().replace(c, CTX, 'w1', put) ],
		                [ 'JSON Patch remove', () => h().patch(c, jp, 'w1', [ { op: 'remove', path: '/mode' } ]) ],
		                [ 'JSON Patch replace', () => h().patch(c, jp, 'w1', [ { op: 'replace', path: '/mode', value: null } ]) ],
		                [ 'JSON Patch move', () => h().patch(c, jp, 'w1', [ { op: 'move', from: '/mode', path: '/network' } ]) ],
		                [ 'create', () => h().create(c, CTX, { id: 'w2', device: 'radio0', ssid: 'x', mode: null }) ] ])
			t.assert_equal(w[1]().status, 200, w[0]);
		t.assert_equal(c._state.uci.wireless.w1.mode, null);
	});

	// mac80211.sh skips an SSID in mode wds, as it skips ahdemo and a section without a mode.
	t.it('refuses mode wds on write, and a stored one is no error', () => {
		let c = stored({ mode: 'wds', disabled: '1' });
		t.assert_equal(read_back(c).mode, 'wds');
		t.assert_deep_equal(h().sweep(c), []);
		t.assert_equal(h().patch(c, CTX, 'w1', { ssid: 'home2', disabled: false }).status, 200);
		t.assert_equal(h().patch(c, CTX, 'w1', { mode: 'wds', ssid: 'home3' }).status, 200);
		c = stored({ mode: 'ap' });
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { mode: 'wds' }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'mode', 'not_in_enum' ] ]);
	});

	t.it('refuses an SSID over 32 bytes in every mode, live where a daemon reads it', () => {
		t.assert_deep_equal(codes({ ssid: bytes(32) }, 'ssid'), []);
		t.assert_deep_equal(codes({ ssid: 'é' + bytes(30) }, 'ssid'), []);
		t.assert_deep_equal(codes({ ssid: 'é' + bytes(31) }, 'ssid'), [ 'out_of_range' ]);
		// hostapd gets the JSON text of a stored list, which is longer than its entries joined.
		t.assert_deep_equal(map(h().sweep(stored({ ssid: [ 'home', 'guest', 'net', 'x', 'y' ] }))[0]?.errors, (e) => [ e.field, e.code, e.live ]),
		                    [ [ 'ssid', 'out_of_range', true ] ]);
		for (let m in [ 'ap', 'sta', 'adhoc' ])
			t.assert_deep_equal(live({ mode: m, ssid: bytes(33) }, 'ssid'), [ true ], m);
		for (let b in [ { mode: 'monitor' }, { mode: 'mesh' }, { mode: 'ap', disabled: true } ])
			t.assert_deep_equal(live({ ...b, ssid: bytes(33) }, 'ssid'), [ false ], b);
		let c = stored({ mode: 'mesh', ssid: bytes(40) });
		let r = h().patch(c, CTX, 'w1', { ssid: bytes(40) });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field), [ 'ssid' ]);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { mode: 'ap' }).body.errors, (e) => e.field), [ 'ssid' ]);
	});

	t.it('takes an access point key of 8 to 63 bytes, or of 64 hex digits but with plain sae', () => {
		for (let enc in [ 'psk', 'psk2', 'psk-mixed+ccmp', 'sae', 'sae-mixed' ])
			for (let k in [ bytes(8), bytes(63), 'é' + bytes(61) ])
				t.assert_deep_equal(codes({ encryption: enc, key: k }, 'key'), [], [ enc, k ]);
		for (let enc in [ 'psk2', 'sae-mixed' ])
			t.assert_deep_equal(codes({ encryption: enc, key: H64 }, 'key'), [], enc);
		for (let enc in [ 'wpa2', 'none' ])
			t.assert_deep_equal(codes({ encryption: enc, key: 'x' }, 'key'), [], enc);
	});

	t.it('refuses an access point key that wifi-scripts or hostapd refuses, without naming it', () => {
		let cases = [
			[ { encryption: 'psk2', key: bytes(7) }, 'out_of_range' ],
			[ { encryption: 'psk2', key: bytes(65) }, 'out_of_range' ],
			[ { encryption: 'psk2', key: 'é' + bytes(62) }, 'invalid_format' ],
			[ { encryption: 'psk2', key: substr(H64, 1) + 'g' }, 'invalid_format' ],
			[ { encryption: 'sae', key: H64 }, 'conflict' ],
			[ { encryption: 'sae+ccmp', key: H64 }, 'conflict' ],
		];
		for (let c in cases) {
			let e = errs(c[0], 'key');
			t.assert_deep_equal(map(e, (x) => x.code), [ c[1] ], c[0]);
			t.assert_equal(index(e[0].message, c[0].key), -1, c[0]);
		}
		// ap.uc counts the entries of a list, two here.
		t.assert_deep_equal(map(filter(wiface.validate_new({ encryption: 'psk2', key: [ 'abcdefgh', 'ijklmnop' ] }),
		                               (e) => e.field == 'key'), (e) => e.code), [ 'out_of_range' ]);
		t.assert_deep_equal(live({ mode: 'ap', encryption: 'psk2', key: bytes(7), disabled: true }, 'key'), [ false ]);
		t.assert_deep_equal(codes({ mode: 'monitor', encryption: 'psk2', key: bytes(7) }, 'key'), []);
	});

	// supplicant.uc quotes every key, so wpa_supplicant reads it as a passphrase, a key of 64 hex digits
	// too. It checks a passphrase given as psk, and not one given as sae_password, which plain sae and
	// mesh get.
	t.it('refuses a station key that wpa_supplicant refuses as a passphrase', () => {
		for (let m in [ 'sta', 'adhoc' ]) {
			for (let enc in [ 'psk2', 'sae-mixed' ]) {
				for (let k in [ bytes(7), bytes(64), H64 ])
					t.assert_deep_equal(codes({ mode: m, encryption: enc, key: k }, 'key'), [ 'out_of_range' ], [ m, enc, k ]);
				for (let k in [ bytes(8) + '\t', bytes(8) + '\x7f' ])
					t.assert_deep_equal(codes({ mode: m, encryption: enc, key: k }, 'key'), [ 'invalid_format' ], [ m, enc, k ]);
				// The schema check refuses a carriage return, and a 422 keeps only the error of validate_new().
				t.assert_deep_equal(codes({ mode: m, encryption: enc, key: bytes(8) + '\r' }, 'key'),
				                    [ 'invalid_format', 'invalid_format' ], [ m, enc ]);
				for (let k in [ bytes(8), bytes(63), 'pässwörd', 'a b c d e' ])
					t.assert_deep_equal(codes({ mode: m, encryption: enc, key: k }, 'key'), [], [ m, enc, k ]);
			}
			for (let k in [ 'abc', H64, 'ab\tc' ])
				t.assert_deep_equal(codes({ mode: m, encryption: 'sae', key: k }, 'key'), [], [ m, k ]);
		}
		t.assert_deep_equal(codes({ mode: 'sta', encryption: 'psk2', key: bytes(8) + '\n' }, 'key'),
		                    [ 'invalid_format', 'invalid_format' ]);
		t.assert_deep_equal(codes({ mode: 'mesh', encryption: 'psk2', key: 'abc' }, 'key'), []);
	});

	t.it('refuses a station key that wpa_supplicant cuts at a comment, without naming it', () => {
		for (let m in [ 'sta', 'adhoc', 'mesh' ])
			for (let k in [ 'ab"cdef#gh', '"a"b"c#defgh', 'abc"de"f"#gh"' ]) {
				let e = errs({ mode: m, encryption: 'sae', key: k }, 'key');
				t.assert_deep_equal(map(e, (x) => x.code), [ 'invalid_format' ], [ m, k ]);
				t.assert_equal(index(e[0].message, k), -1);
			}
		for (let k in [ 'abcdef#gh', 'a"bc"def#gh', '#"abcdefgh', 'ab"cdefgh' ])
			t.assert_deep_equal(codes({ mode: 'sta', encryption: 'psk2', key: k }, 'key'), [], k);
		t.assert_deep_equal(codes({ mode: 'ap', encryption: 'psk2', key: 'ab"cdef#gh' }, 'key'), []);
	});

	t.it('refuses a nasid over 253 bytes on an EAP access point', () => {
		let eap = { encryption: 'wpa2', key: 'x' };
		t.assert_deep_equal(codes({ ...eap, nasid: bytes(253) }, 'nasid'), []);
		t.assert_deep_equal(codes({ ...eap, nasid: bytes(254) }, 'nasid'), [ 'out_of_range' ]);
		t.assert_deep_equal(codes({ ...eap, nasid: 'é' + bytes(252) }, 'nasid'), [ 'out_of_range' ]);
		t.assert_deep_equal(codes({ encryption: 'wpa3-mixed+ccmp', key: 'x', nasid: bytes(254) }, 'nasid'), [ 'out_of_range' ]);
		t.assert_deep_equal(live({ mode: 'ap', ...eap, disabled: true, nasid: bytes(254) }, 'nasid'), [ false ]);
		for (let b in [ { mode: 'sta', ...eap }, { encryption: 'psk2', key: 'correcthorse' } ])
			t.assert_deep_equal(codes({ ...b, nasid: bytes(254) }, 'nasid'), [], b);
	});

	t.it('refuses 802.11r with owe on an access point', () => {
		t.assert_deep_equal(codes({ mode: 'ap', encryption: 'owe', ieee80211r: true }, 'ieee80211r'), [ 'conflict' ]);
		t.assert_deep_equal(live({ mode: 'ap', encryption: 'owe', ieee80211r: true, disabled: true }, 'ieee80211r'), [ false ]);
		for (let b in [ { encryption: 'owe' }, { mode: 'sta', encryption: 'owe', ieee80211r: true },
		                { encryption: 'sae', key: 'correcthorse', ieee80211r: true } ])
			t.assert_deep_equal(codes(b, 'ieee80211r'), [], b);
	});

	t.it('reads reassociation_deadline and r0_key_lifetime as wifi-scripts converts them', () => {
		for (let c in [ [ ' 500', 500 ], [ '0x10', 16 ], [ '010', 10 ], [ '1000.9', 1000 ], [ '1e4', 10000 ],
		                [ '500x', 0 ], [ [ '20000' ], 0 ], [ null, null ] ]) {
			let r = wiface.fromUci({ '.name': 'w1', '.anonymous': false, reassociation_deadline: c[0], r0_key_lifetime: c[0] }, null);
			t.assert_equal(r.reassociation_deadline, c[1], c[0]);
			t.assert_equal(r.r0_key_lifetime, c[1], c[0]);
		}
	});

	t.it('refuses a reassociation_deadline outside 1000 to 65535, live on an SSID that wifi-scripts sets up', () => {
		for (let v in [ 1000, 65535 ])
			t.assert_deep_equal(codes({ reassociation_deadline: v }, 'reassociation_deadline'), [], v);
		for (let v in [ 999, 65536 ])
			t.assert_deep_equal(codes({ reassociation_deadline: v }, 'reassociation_deadline'), [ 'out_of_range' ], v);
		for (let m in [ 'ap', 'sta', 'adhoc', 'mesh' ])
			t.assert_deep_equal(live({ mode: m, reassociation_deadline: 0 }, 'reassociation_deadline'), [ true ], m);
		for (let b in [ { mode: 'monitor' }, { mode: 'ap', disabled: true } ])
			t.assert_deep_equal(live({ ...b, reassociation_deadline: 0 }, 'reassociation_deadline'), [ false ], b);
		let c = stored({ disabled: '1', reassociation_deadline: ' 500' });
		t.assert_equal(length(h().sweep(c)), 1);
		let body = read_back(c);
		body.ssid = 'home2';
		let rep = h().replace(c, CTX, 'w1', body);
		t.assert_equal(rep.status, 422, rep.body);
		t.assert_deep_equal(map(rep.body.errors, (e) => e.field), [ 'reassociation_deadline' ]);
		t.assert_deep_equal(map(h().patch(c, CTX, 'w1', { disabled: false }).body.errors, (e) => e.field), [ 'reassociation_deadline' ]);
	});

	t.it('refuses a negative r0_key_lifetime, live while hostapd reads the key holder lists', () => {
		t.assert_deep_equal(codes({ r0_key_lifetime: 0 }, 'r0_key_lifetime'), []);
		t.assert_deep_equal(codes({ r0_key_lifetime: -1 }, 'r0_key_lifetime'), [ 'out_of_range' ]);
		t.assert_deep_equal(live({ ...FT, r0_key_lifetime: -1 }, 'r0_key_lifetime'), [ true ]);
		t.assert_deep_equal(live({ ...FT, ft_psk_generate_local: true, r0_key_lifetime: -1 }, 'r0_key_lifetime'), [ false ]);
	});

	// The form of mobility_domain and r1_key_holder is a rule of validate_new() rather than a schema
	// pattern, so a newline does not hide it, and the sweep marks each error live or not.
	t.it('a write is refused for a stored mobility_domain or r1_key_holder in another form', () => {
		let c = stored({ encryption: 'sae', mobility_domain: 'xyz', r1_key_holder: 'xyz', disabled: '1' });
		let body = read_back(c);
		body.ssid = 'home2';
		let rep = h().replace(c, CTX, 'w1', body);
		t.assert_equal(rep.status, 422, rep.body);
		t.assert_deep_equal(sort(map(rep.body.errors, (e) => e.field + ' ' + e.code)),
		                    sort([ 'mobility_domain invalid_format', 'r1_key_holder invalid_format' ]));
		t.assert_equal(h().patch(c, { ...CTX, json_patch: true }, 'w1', [ { op: 'replace', path: '/ssid', value: 'home3' } ]).status, 422);
		t.assert_equal(h().patch(c, CTX, 'w1', { ieee80211r: true }).status, 422);
		t.assert_deep_equal(sort(map(h().patch(c, CTX, 'w1', { ft_psk_generate_local: false, disabled: false }).body.errors,
		                        (e) => e.field + ' ' + e.code)),
		                    sort([ 'mobility_domain invalid_format', 'r1_key_holder invalid_format' ]));
		c = stored({ mobility_domain: '4f5\n', r1_key_holder: '02aabbccdde\n' });
		t.assert_deep_equal(map(h().sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]),
		                    [ [ 'mobility_domain', 'invalid_format', false ], [ 'mobility_domain', 'invalid_format', false ],
		                      [ 'r1_key_holder', 'invalid_format', false ], [ 'r1_key_holder', 'invalid_format', false ] ]);
		let r = h().patch(c, CTX, 'w1', { ieee80211r: true, mobility_domain: '4f5\n' });
		t.assert_deep_equal(map(filter(r.body.errors, (e) => e.field == 'mobility_domain'), (e) => e.message),
		                    [ 'must not contain a newline: wifi-scripts writes it into the daemon\'s config as one line',
		                      'must be 4 hex digits: hostapd refuses its whole config for another mobility domain' ]);
	});
});

// netifd converts these with `+v`, so as_int read a stored ` 6` as nothing, and a PUT of the read
// removed the channel that wifi-scripts used.
t.describe('wireless/devices reads its numbers as wifi-scripts does', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(widev, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	function radio(opts) {
		return ubus.stub({ uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', ...opts },
		} } });
	}

	t.it('reads whitespace, hex and a fraction as +v does, and other text as 0', () => {
		for (let p in [ [ ' 6', 6 ], [ '0x6', 6 ], [ '6.5', 6 ], [ 'six', 0 ] ])
			t.assert_equal(h.get_one(radio({ channel: p[0] }), ctx, 'radio0').body.channel, p[1], p[0]);
		t.assert_equal(h.get_one(radio({ channel: 'auto' }), ctx, 'radio0').body.channel, 'auto');
		t.assert_equal(h.get_one(radio({ txpower: ' 20' }), ctx, 'radio0').body.txpower, 20);
	});

	t.it('a PUT of the read keeps a stored channel that wifi-scripts reads', () => {
		let c = radio({ channel: ' 6' });
		let body = h.get_one(c, ctx, 'radio0').body;
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'radio0', body).status, 200);
		t.assert_equal(c._state.uci.wireless.radio0.channel, '6');
	});

	// A radio with a power above 30, which iw clamps, a channel above 233 or a radio index below 0
	// still comes up, so a stored one is no error. A write refuses one that it sends.
	t.it('refuses a number outside its range on write, and takes a write that leaves a stored one alone', () => {
		t.assert_equal(h.create(radio({}), ctx, { type: 'mac80211', txpower: 40 }).status, 422);
		t.assert_equal(h.create(radio({}), ctx, { type: 'mac80211', radio: -1 }).status, 422);
		let c = radio({ txpower: '40', channel: '240' });
		t.assert_deep_equal(h.sweep(c), []);
		t.assert_equal(h.patch(c, ctx, 'radio0', { disabled: true }).status, 200);
		t.assert_deep_equal(map(h.patch(c, ctx, 'radio0', { txpower: 41 }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'txpower', 'out_of_range' ] ]);
		t.assert_equal(h.patch(c, ctx, 'radio0', { txpower: 20 }).status, 200);
		t.assert_equal(c._state.uci.wireless.radio0.channel, '240');
	});

	// Only a cell_density outside 0 to 3 stops the radio, in wifi-scripts' validate.uc, so only it
	// blocks every write of the radio.
	t.it('refuses a write while the radio stores a cell_density that stops it', () => {
		t.assert_equal(h.patch(radio({ band: '6g', channel: '233', disabled: '1' }), ctx, 'radio0', { disabled: false }).status, 200);
		t.assert_equal(h.patch(radio({ txpower: '31', disabled: '1' }), ctx, 'radio0', { disabled: false }).status, 200);
		let c = radio({ cell_density: '4', disabled: '1' });
		t.assert_equal(h.patch(c, ctx, 'radio0', { channel: 6 }).status, 422);
		t.assert_deep_equal(map(h.patch(c, ctx, 'radio0', { disabled: false }).body.errors, (e) => [ e.field, e.code ]),
		                    [ [ 'cell_density', 'out_of_range' ] ]);
	});

	t.it('takes a 6 GHz channel up to 233', () => {
		t.assert_equal(h.create(radio({}), ctx, { type: 'mac80211', band: '6g', channel: 233 }).status, 200);
		t.assert_equal(h.create(radio({}), ctx, { type: 'mac80211', band: '6g', channel: 234 }).status, 422);
	});
});

// netifd skips a disabled SSID, and sets up no SSID of a radio that is disabled or missing, so the
// daemons read the values of an SSID only while the SSID and its radio are enabled (#249).
t.describe('wireless SSID values count while the SSID and its radio are enabled', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let ctx = { request_id: "01hx0000000000000000000000" };
	let ifaces = handler.make(wiface, { tx });
	let radios = handler.make(widev, { tx });
	const INJECTED = 'abcdefgh\nssid2="x"';
	function box(radio1, ssids) {
		return ubus.stub({ uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g' },
			radio1: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '5g', ...radio1 },
			...ssids,
		} } });
	}
	function ssid(extra) {
		return { '.type': 'wifi-iface', '.anonymous': false, device: 'radio1', mode: 'ap', ssid: 'home',
		         encryption: 'psk2', key: 'correcthorse', ...extra };
	}
	function fields(r) {
		return map(r.body?.errors ?? [], (e) => [ e.field, e.code ]);
	}
	// A stored error answers 422 on every write (#308), so only the sweep still shows whether the
	// radio counts as on.
	function live(c) {
		return map(filter(ifaces.sweep(c)[0].errors, (e) => e.field == 'key'), (e) => e.live);
	}

	// v4 (#308): the stored bad value blocks the enable too, on a disabled or missing radio
	// as anywhere else, and a new bad value is refused as well.
	t.it('an SSID on a disabled or missing radio is refused while it holds a bad value, and still refuses a new one', () => {
		for (let dev in [ 'radio1', 'radio9', 'w0' ]) {
			let c = box({ disabled: '1' }, { w0: ssid({ device: 'radio0' }), w1: ssid({ device: dev, disabled: '1', key: INJECTED }) });
			let r = ifaces.patch(c, ctx, 'w1', { disabled: false });
			t.assert_equal(r.status, 422, dev);
			t.assert_deep_equal(fields(r), [ [ 'key', 'invalid_format' ] ], dev);
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { key: 'abcdefgh\nssid3="y"' })),
			                    [ [ 'key', 'invalid_format' ] ], dev);
		}
	});

	t.it('moving an SSID with a stored bad value is refused, onto an enabled radio or off it', () => {
		for (let dev in [ 'radio1', 'radio9' ]) {
			let c = box({ disabled: '1' }, { w1: ssid({ device: dev, key: INJECTED }) });
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { device: 'radio0' })), [ [ 'key', 'invalid_format' ] ], dev);
			t.assert_equal(c._state.uci.wireless.w1.device, dev);
		}
		let c = box({ disabled: '1' }, { w1: ssid({ device: 'radio0', key: INJECTED }) });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: 'radio1' }).status, 422);
	});

	t.it('an SSID that names several radios, as words or as a list, is refused while it holds a bad value', () => {
		for (let p in [ 'radio1 radio0', [ 'radio1', 'radio0' ], 'radio1 radio9' ]) {
			let c = box({ disabled: '1' }, { w1: ssid({ device: p, disabled: '1', key: INJECTED }) });
			let r = ifaces.patch(c, ctx, 'w1', { disabled: false });
			t.assert_equal(r.status, 422, p);
			t.assert_deep_equal(fields(r), [ [ 'key', 'invalid_format' ] ], p);
		}
	});

	t.it('a multi-radio SSID stored as lists reads them as arrays, takes a write, and is no error', () => {
		let c = box({}, { w1: ssid({ device: [ 'radio1', 'radio0' ], network: [ 'lan', 'guest' ] }) });
		t.assert_deep_equal(ifaces.sweep(c), []);
		let read = ifaces.get_one(c, ctx, 'w1').body;
		t.assert_deep_equal([ read.device, read.network ], [ [ 'radio1', 'radio0' ], [ 'lan', 'guest' ] ]);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'home2' }).status, 200);
		t.assert_deep_equal(c._state.uci.wireless.w1.device, [ 'radio1', 'radio0' ]);
		for (let k in [ 'id', 'managed', 'runtime', 'has_key', 'has_r0kh', 'has_r1kh' ]) delete read[k];
		t.assert_equal(ifaces.replace(c, ctx, 'w1', { ...read, device: [ 'radio0' ] }).status, 200);
		t.assert_deep_equal(c._state.uci.wireless.w1.device, 'radio0');
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { device: [] })), [ [ 'device', 'required' ] ]);
	});

	// LuCI writes an EAP SSID without a key, since the RADIUS server holds the secret.
	t.it('a stored EAP SSID without a key takes a write, and a write that changes to another EAP mode needs one', () => {
		let c = box({}, { w1: ssid({ encryption: 'wpa2', key: null, auth_server: '192.0.2.9' }) });
		t.assert_deep_equal(ifaces.sweep(c), []);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { encryption: 'wpa2' }).status, 200);
		let read = ifaces.get_one(c, ctx, 'w1').body;
		for (let k in [ 'id', 'managed', 'runtime', 'has_key', 'has_r0kh', 'has_r1kh' ]) delete read[k];
		t.assert_equal(ifaces.replace(c, ctx, 'w1', read).status, 200);
		t.assert_equal(c._state.uci.wireless.w1.key, null);
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { encryption: 'wpa3' })), [ [ 'key', 'required' ] ]);
		t.assert_deep_equal(fields(ifaces.replace(c, ctx, 'w1', { ...read, encryption: 'wpa-mixed' })), [ [ 'key', 'required' ] ]);
	});

	// netifd splits device and network at any whitespace. wifi-scripts makes one text of a list that
	// uci holds for the other four: a template string gives the JSON text of an SSID list, and the
	// others are written as their entries joined by spaces.
	t.it('each list option reads as wifi-scripts takes it, stored as a list or not, and a PUT of the read passes', () => {
		const CASES = [
			[ 'device', 'radio1', [ 'radio1' ], 'radio1' ],
			[ 'device', ' radio1\tradio0\n', [ 'radio1', 'radio0' ], [ 'radio1', 'radio0' ] ],
			[ 'device', [ 'radio1', 'radio0' ], [ 'radio1', 'radio0' ], [ 'radio1', 'radio0' ] ],
			[ 'network', 'lan', [ 'lan' ], 'lan' ],
			[ 'network', 'lan\nguest', [ 'lan', 'guest' ], [ 'lan', 'guest' ] ],
			[ 'network', [ 'lan' ], [ 'lan' ], 'lan' ],
			[ 'ssid', 'home net', 'home net', 'home net' ],
			[ 'ssid', [ 'home', 'net' ], '[ "home", "net" ]', '[ "home", "net" ]' ],
			[ 'nasid', 'ap 1', 'ap 1', 'ap 1' ],
			[ 'nasid', [ 'ap', '1' ], 'ap 1', 'ap 1' ],
			[ 'mobility_domain', '4f57', '4f57', '4f57' ],
			[ 'mobility_domain', [ '4f57' ], '4f57', '4f57' ],
			[ 'r1_key_holder', '02aabbccddee', '02aabbccddee', '02aabbccddee' ],
			[ 'r1_key_holder', [ '02aabbccddee' ], '02aabbccddee', '02aabbccddee' ],
		];
		for (let k in CASES) {
			let c = box({}, { w1: ssid({ ieee80211r: '1', ft_psk_generate_local: '0', [k[0]]: k[1] }) });
			t.assert_deep_equal(ifaces.sweep(c), [], k);
			let read = ifaces.get_one(c, ctx, 'w1').body;
			t.assert_deep_equal(read[k[0]], k[2], k);
			for (let f in [ 'id', 'managed', 'runtime', 'has_key', 'has_r0kh', 'has_r1kh' ]) delete read[f];
			t.assert_equal(ifaces.replace(c, ctx, 'w1', read).status, 200, k);
			t.assert_deep_equal(c._state.uci.wireless.w1[k[0]], k[3], k);
			t.assert_deep_equal(ifaces.get_one(c, ctx, 'w1').body[k[0]], k[2], k);
		}
	});

	t.it('a text option stored as a list takes a write, and a write that sends a list is refused', () => {
		let c = box({}, { w1: ssid({ nasid: [ 'ap', '1' ], ssid: [ 'home', 'net' ] }) });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		t.assert_deep_equal([ c._state.uci.wireless.w1.ssid, c._state.uci.wireless.w1.nasid ], [ [ 'home', 'net' ], [ 'ap', '1' ] ]);
		for (let p in [ [ 'ssid', 'ab' ], [ 'nasid', 'ab' ], [ 'mobility_domain', '4f57' ], [ 'r1_key_holder', '02aabbccddee' ] ])
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { [p[0]]: [ p[1] ] })), [ [ p[0], 'invalid_type' ] ], p[0]);
	});

	t.it('reads the disabled option of the radio as netifd does', () => {
		for (let p in [ [ 'true', false ], [ '0', true ], [ 'yes', true ] ])
			t.assert_deep_equal(live(box({ disabled: p[0] }, { w1: ssid({ key: INJECTED }) })), [ p[1] ], p[0]);
	});

	t.it('the sweep counts an SSID live while one radio that it names, as words or as a list, is on', () => {
		for (let p in [ [ 'radio1 radio0', true ], [ [ 'radio1', 'radio0' ], true ], [ 'radio1 radio9', false ], [ 'radio9', false ] ])
			t.assert_deep_equal(live(box({ disabled: '1' }, { w1: ssid({ device: p[0], key: INJECTED }) })), [ p[1] ], p[0]);
	});

	t.it('the sweep lists the SSID once, live only on an enabled radio, and no radio', () => {
		for (let p in [ [ { disabled: '1' }, false ], [ {}, true ] ]) {
			let c = box(p[0], { w1: ssid({ key: INJECTED }) });
			t.assert_deep_equal(map(ifaces.sweep(c), (s) => [ s.id, map(s.errors, (e) => [ e.field, e.live ]) ]),
			                    [ [ 'w1', [ [ 'key', p[1] ] ] ] ], p[0]);
			t.assert_deep_equal(radios.sweep(c), [], p[0]);
		}
	});

	t.it('turning a radio on is refused while an enabled SSID of it holds a value that a daemon refuses', () => {
		let c = box({ disabled: '1' }, { w1: ssid({ key: INJECTED }), w2: ssid({ device: 'radio0 radio1', nasid: 'ap1\nx=1' }),
		                                 w3: ssid({ device: 'radio0', key: INJECTED }) });
		let r = radios.patch(c, ctx, 'radio1', { disabled: false });
		t.assert_deep_equal(fields(r), [ [ 'disabled', 'conflict' ] ]);
		t.assert_true(index(r.body.errors[0].message, ': w1 (key), w2 (nasid)') > 0, r.body.errors[0].message);
		t.assert_equal(index(r.body.errors[0].message, 'w3'), -1);
		t.assert_equal(c._state.uci.wireless.radio1.disabled, '1');
	});

	t.it('the refusal names SSIDs and fields, and no secret', () => {
		const H32 = '00112233445566778899aabbccddeeff';
		let c = box({ disabled: '1' }, { w1: ssid({ encryption: 'sae', key: 'hunter22\nssid2="x"', ieee80211r: '1', ft_psk_generate_local: '0',
		                                            r0kh: [ 'ff:ff:ff:ff:ff:ff,*,' + H32 + '\nwpa_passphrase=topsecret' ] }) });
		let m = radios.patch(c, ctx, 'radio1', { disabled: false }).body.errors[0].message;
		t.assert_true(index(m, 'w1 (key, r0kh[0])') > 0, m);
		for (let s in [ 'hunter22', 'topsecret', H32 ])
			t.assert_equal(index(m, s), -1, s);
	});

	// A PUT validates before it looks the section up, and it cannot create the radio.
	t.it('a PUT or a PATCH of a radio that uci does not hold answers 404, whatever its SSIDs hold', () => {
		let c = box({}, { w1: ssid({ device: 'radio7', key: INJECTED }) });
		t.assert_equal(radios.replace(c, ctx, 'radio7', { type: 'mac80211' }).status, 404);
		t.assert_equal(radios.patch(c, ctx, 'radio7', { channel: 6 }).status, 404);
		t.assert_deep_equal(fields(radios.create(c, ctx, { id: 'radio7', type: 'mac80211' })), [ [ 'disabled', 'conflict' ] ]);
	});

	t.it('turning a radio on passes when its SSIDs are disabled or clean, whatever another radio holds', () => {
		for (let ssids in [ { w1: ssid({ disabled: '1', key: INJECTED }) }, { w1: ssid({}) },
		                    { w1: ssid({ device: 'radio0', key: INJECTED }) } ]) {
			let c = box({ disabled: '1' }, ssids);
			t.assert_equal(radios.patch(c, ctx, 'radio1', { disabled: false }).status, 200, sprintf("%J", ssids));
		}
	});

	t.it('an SSID without a mode, which wifi-scripts does not set up, blocks no radio enable and has no live error', () => {
		let c = box({ disabled: '1' }, { w1: ssid({ mode: null, key: 'short' }) });
		t.assert_equal(radios.patch(c, ctx, 'radio1', { disabled: false }).status, 200);
		t.assert_deep_equal(map(ifaces.sweep(c), (s) => [ s.id, map(s.errors, (e) => [ e.field, e.live ]) ]),
		                    [ [ 'w1', [ [ 'key', false ] ] ] ]);
		c = box({ disabled: '1' }, { w1: ssid({ key: 'short' }) });
		t.assert_deep_equal(fields(radios.patch(c, ctx, 'radio1', { disabled: false })), [ [ 'disabled', 'conflict' ] ]);
	});

	t.it('a write that leaves a radio on, or off, is not checked against its SSIDs', () => {
		for (let radio1 in [ {}, { disabled: '1' } ])
			t.assert_equal(radios.patch(box(radio1, { w1: ssid({ key: INJECTED }) }), ctx, 'radio1', { channel: 36 }).status,
			               200, sprintf("%J", radio1));
	});

	t.it('a PUT of the read that turns the radio on is checked', () => {
		for (let p in [ [ INJECTED, [ 422, [ [ 'disabled', 'conflict' ] ] ] ], [ 'correcthorse', [ 200, [] ] ] ]) {
			let c = box({ disabled: '1' }, { w1: ssid({ key: p[0] }) });
			let body = radios.get_one(c, ctx, 'radio1').body;
			for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
			body.disabled = false;
			let r = radios.replace(c, ctx, 'radio1', body);
			t.assert_deep_equal([ r.status, fields(r) ], p[1], p[0]);
		}
	});

	// netifd skips a wifi-device without a type before it reads disabled (wireless.uc:142-148).
	t.it('a radio without a type counts as off, and a write that gives it one turns it on', () => {
		// A list indexes no handler in netifd either.
		for (let none in [ null, [ 'mac80211' ] ]) {
			let c = box({ type: none }, { w0: ssid({ device: 'radio0' }), w1: ssid({ disabled: '1', key: INJECTED }) });
			// v4 (#308): the stored key blocks the enable even though the radio counts as off.
			let r = ifaces.patch(c, ctx, 'w1', { disabled: false });
			t.assert_equal(r.status, 422, none);
			t.assert_deep_equal(fields(r), [ [ 'key', 'invalid_format' ] ], none);
			// The radio write turns it on; w1 is still disabled, so no SSID of it is checked.
			let rr = radios.patch(c, ctx, 'radio1', { type: 'mac80211' });
			t.assert_equal(rr.status, 200, none);
			t.assert_deep_equal(fields(rr), [], none);
			t.assert_equal(c._state.uci.wireless.radio1.type, 'mac80211', none);
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { device: 'radio0' })), [ [ 'key', 'invalid_format' ] ], none);

			c = box({ type: none }, { w1: ssid({ key: INJECTED }) });
			t.assert_deep_equal(live(c), [ false ], none);
			t.assert_deep_equal(fields(radios.patch(c, ctx, 'radio1', { type: 'mac80211' })), [ [ 'disabled', 'conflict' ] ], none);
			t.assert_deep_equal(c._state.uci.wireless.radio1.type, none, none);
		}
		let c = box({ type: null }, { w1: ssid({ key: INJECTED }) });
		t.assert_deep_equal(map(filter(radios.sweep(c), (r) => r.id == 'radio1')[0].errors, (e) => e.field), [ 'type' ]);

		c = box({ type: null, cell_density: '5' }, {});
		let density = filter(filter(radios.sweep(c), (r) => r.id == 'radio1')[0].errors, (e) => e.field == 'cell_density');
		t.assert_deep_equal(map(density, (e) => e.live), [ false ]);
		t.assert_deep_equal(fields(radios.patch(c, ctx, 'radio1', { type: 'mac80211' })), [ [ 'cell_density', 'out_of_range' ] ]);
	});

	// mac80211.uc writes the radio with no disabled option, here disabled as LuCI does when its last SSID
	// goes, and the SSID with encryption none, or owe and country 00 on 6 GHz, and an empty key, which
	// uci does not store.
	t.it('a radio and its SSID as wifi config writes them take an enable of both, on every band', () => {
		for (let b in [ [ '2g', 'HT20', 'none' ], [ '5g', 'VHT80', 'none' ], [ '6g', 'HE80', 'owe' ] ]) {
			let c = ubus.stub({ uci: { wireless: {
				radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', path: 'platform/soc/18000000.wifi',
				          band: b[0], channel: 'auto', htmode: b[1], ...((b[0] == '6g') ? { country: '00' } : {}), disabled: '1' },
				default_radio0: { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0', network: 'lan', mode: 'ap',
				                  ssid: 'OpenWrt', encryption: b[2], disabled: '1' },
			} } });
			t.assert_equal(ifaces.patch(c, ctx, 'default_radio0', { disabled: false }).status, 200, b[0]);
			t.assert_equal(radios.patch(c, ctx, 'radio0', { disabled: false }).status, 200, b[0]);
			t.assert_deep_equal(ifaces.sweep(c), [], b[0]);
		}
	});

	t.it('a create of a radio that an enabled SSID names is checked, unless it disables the radio', () => {
		let c = box({}, { w1: ssid({ device: 'radio2', key: INJECTED }) });
		t.assert_deep_equal(fields(radios.create(c, ctx, { id: 'radio2', type: 'mac80211' })), [ [ 'disabled', 'conflict' ] ]);
		t.assert_equal(c._state.uci.wireless.radio2, null);
		t.assert_equal(radios.create(c, ctx, { id: 'radio2', type: 'mac80211', disabled: true }).status, 200);
	});
});

t.describe('wireless.interfaces WEP needs WEP in the daemon of the mode', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let ctx = { request_id: "01hx0000000000000000000000" };
	let ifaces = handler.make(wiface, { tx });
	let radios = handler.make(widev, { tx });
	const REFUSED = [ [ 'encryption', 'conflict' ] ];
	function box(features, radio0, ssids) {
		return ubus.stub({ features, uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', ...radio0 },
			...ssids,
		} } });
	}
	function wep(extra) {
		return { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0', mode: 'ap', ssid: 'home', encryption: 'wep', ...extra };
	}
	function fields(r) {
		return map(r.body?.errors ?? [], (e) => [ e.field, e.code ]);
	}

	t.it('a write of wep is refused unless the daemon of the mode has WEP', () => {
		for (let p in [ [ 'ap', 'hostapd', 'wpa_supplicant' ], [ 'sta', 'wpa_supplicant', 'hostapd' ],
		                [ 'adhoc', 'wpa_supplicant', 'hostapd' ] ]) {
			let body = { id: 'w1', device: 'radio0', mode: p[0], ssid: 'home', encryption: 'wep' };
			for (let f in [ {}, { [p[1]]: [ 'sae' ] }, { [p[2]]: [ 'wep' ] } ]) {
				let c = box(f, {}, {});
				let r = ifaces.create(c, ctx, body);
				t.assert_deep_equal(fields(r), REFUSED, sprintf("%s %J", p[0], f));
				t.assert_true(index(r.body.errors[0].message, "a " + p[1] + " built with WEP") > 0, r.body.errors[0].message);
				t.assert_equal(c._state.uci.wireless.w1, null, p[0]);
			}
			let c = box({ [p[1]]: [ 'wep' ] }, {}, {});
			t.assert_equal(ifaces.create(c, ctx, body).status, 200, p[0]);
			t.assert_equal(c._state.uci.wireless.w1.encryption, 'wep', p[0]);
		}
	});

	t.it('mode mesh takes no WEP, and mode monitor reads no encryption', () => {
		let both = { hostapd: [ 'wep' ], wpa_supplicant: [ 'wep' ] };
		t.assert_deep_equal(fields(ifaces.create(box(both, {}, {}), ctx, { id: 'w1', device: 'radio0', mode: 'mesh', encryption: 'wep' })),
		                    REFUSED);
		t.assert_equal(ifaces.create(box({}, {}, {}), ctx, { id: 'w1', device: 'radio0', mode: 'monitor', encryption: 'wep' }).status, 200);
	});

	t.it('a stored wep blocks every write of the SSID but the one that changes the encryption', () => {
		let c;
		for (let e in [ 'wep', 'wep-open', 'wep-shared' ]) {
			c = box({}, {}, { w1: wep({ encryption: e }) });
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { ssid: 'other' })), REFUSED, e);
			t.assert_equal(c._state.uci.wireless.w1.ssid, 'home', e);
			t.assert_deep_equal(fields(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body)), REFUSED, e);
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { mode: 'sta' })), REFUSED, e);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { encryption: 'psk2', key: 'correcthorse' }).status, 200, e);
		}

		c = box({}, {}, { w1: wep({ disabled: '1' }) });
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { disabled: false })), REFUSED);
		t.assert_equal(c._state.uci.wireless.w1.disabled, '1');

		c = box({}, { disabled: '1' }, { w1: wep({}) });
		let r = radios.patch(c, ctx, 'radio0', { disabled: false });
		t.assert_deep_equal(fields(r), [ [ 'disabled', 'conflict' ] ]);
		t.assert_true(index(r.body.errors[0].message, ': w1 (encryption)') > 0, r.body.errors[0].message);
	});

	t.it('the sweep lists a stored WEP value, as LuCI spells it too, live only while the SSID is set up', () => {
		for (let p in [ [ {}, {}, [ [ 'w1', [ [ 'encryption', 'conflict', true ] ] ] ] ],
		                [ {}, { disabled: '1' }, [ [ 'w1', [ [ 'encryption', 'conflict', false ] ] ] ] ],
		                [ { hostapd: [ 'wep' ] }, {}, [] ] ]) {
			let swept = ifaces.sweep(box(p[0], p[1], { w1: wep({}) }));
			t.assert_deep_equal(map(swept, (s) => [ s.id, map(s.errors, (e) => [ e.field, e.code, e.live ]) ]), p[2], sprintf("%J", p));
		}
		for (let e in [ 'wep-open', 'wep-shared', 'wep+shared' ]) {
			let errs = ifaces.sweep(box({}, {}, { w1: wep({ encryption: e }) }))[0].errors;
			t.assert_deep_equal(map(filter(errs, (x) => x.code == 'conflict'), (x) => [ x.field, x.live ]), [ [ 'encryption', true ] ], e);
		}
		for (let e in [ 'wep-open', 'wep-shared' ]) {
			let swept = ifaces.sweep(box({ hostapd: [ 'wep' ] }, {}, { w1: wep({ encryption: e }) }));
			t.assert_deep_equal(swept, [], e);
		}
	});

	t.it('asks a daemon only for a WEP value', () => {
		let c = box({}, {}, { w1: wep({ encryption: 'psk2', key: 'correcthorse' }) });
		let asked = [];
		c.wep_support = function(daemon) { push(asked, daemon); return false; };
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200);
		t.assert_deep_equal(ifaces.sweep(c), []);
		t.assert_deep_equal(asked, []);
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { encryption: 'wep' })), REFUSED);
		t.assert_deep_equal(asked, [ 'hostapd' ]);
	});
});

t.describe('wireless.interfaces 802.11k, 802.11v and 802.11w', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let ctx = { request_id: "01hx0000000000000000000000" };
	let ifaces = handler.make(wiface, { tx });
	const VALUES = {
		ieee80211k: true, rrm_neighbor_report: false, rrm_beacon_report: true, bss_transition: true,
		wnm_sleep_mode: true, wnm_sleep_mode_no_keys: true, time_advertisement: 2, time_zone: 'CET-1CEST,M3.5.0,M10.5.0/3',
		proxy_arp: true, ieee80211w: 0, ieee80211w_max_timeout: 2000, ieee80211w_retry_timeout: 300, ocv: 2,
	};
	const STORED = {
		ieee80211k: '1', rrm_neighbor_report: '0', rrm_beacon_report: '1', bss_transition: '1',
		wnm_sleep_mode: '1', wnm_sleep_mode_no_keys: '1', time_advertisement: '2', time_zone: 'CET-1CEST,M3.5.0,M10.5.0/3',
		proxy_arp: '1', ieee80211w: '0', ieee80211w_max_timeout: '2000', ieee80211w_retry_timeout: '300', ocv: '2',
	};
	const UNSET = {
		ieee80211k: false, rrm_neighbor_report: null, rrm_beacon_report: null, bss_transition: false,
		wnm_sleep_mode: false, wnm_sleep_mode_no_keys: false, time_advertisement: 0, time_zone: null,
		proxy_arp: false, ieee80211w: null, ieee80211w_max_timeout: 1000, ieee80211w_retry_timeout: 201, ocv: 0,
	};
	const WNM = [ 'bss_transition', 'wnm_sleep_mode', 'wnm_sleep_mode_no_keys', 'proxy_arp' ];
	const FULL = { hostapd: [ 'eap', 'ocv' ], wpa_supplicant: [ 'eap', 'ocv' ] };
	const MINI = { hostapd: [ 'sae' ], wpa_supplicant: [ 'sae' ] };
	function box(features, options) {
		return ubus.stub({ features, uci: { wireless: { w1: {
			'.type': 'wifi-iface', '.anonymous': false, device: 'radio0', mode: 'ap', ssid: 'home', encryption: 'none', ...options,
		} } } });
	}
	function only(o) {
		let out = {};
		for (let k in VALUES) if (exists(o, k)) out[k] = o[k];
		return out;
	}
	let stored = (c) => only(c._state.uci.wireless.w1);
	let fields = (r) => map(r.body?.errors ?? [], (e) => [ e.field, e.code ]);

	t.it('a create stores each option, and a read gives it back', () => {
		let c = box(FULL, {});
		let r = ifaces.create(c, ctx, { id: 'w2', device: 'radio0', mode: 'ap', ssid: 'x', encryption: 'none', ...VALUES });
		t.assert_equal(r.status, 200, sprintf("%J", r.body));
		t.assert_deep_equal(only(c._state.uci.wireless.w2), STORED);
		t.assert_deep_equal(only(r.body), VALUES);
	});

	t.it('an unset option reads as what the platform does, and a write stores none of them', () => {
		let c = box(FULL, {});
		t.assert_deep_equal(only(ifaces.get_one(c, ctx, 'w1').body), UNSET);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200);
		t.assert_deep_equal(stored(c), {});
	});

	t.it('a PATCH with null and a PUT that leaves it out both remove each option', () => {
		let nulls = {};
		for (let k in VALUES) nulls[k] = null;
		let c = box(FULL, STORED);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', nulls).status, 200);
		t.assert_deep_equal(stored(c), {});
		c = box(FULL, STORED);
		t.assert_equal(ifaces.replace(c, ctx, 'w1', { device: 'radio0', mode: 'ap', ssid: 'home', encryption: 'none' }).status, 200);
		t.assert_deep_equal(stored(c), {});
		c = box(FULL, STORED);
		t.assert_equal(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body).status, 200);
		t.assert_deep_equal(stored(c), STORED);
	});

	t.it('off removes an option whose line a small hostapd refuses, and stores 0 for a report', () => {
		let c = box(MINI, STORED);
		let off = { ocv: 0, time_advertisement: 0, ieee80211k: false, rrm_beacon_report: false };
		for (let f in WNM) off[f] = false;
		t.assert_equal(ifaces.patch(c, ctx, 'w1', off).status, 200);
		t.assert_deep_equal(stored(c), { rrm_neighbor_report: '0', rrm_beacon_report: '0', time_zone: STORED.time_zone,
		                                 ieee80211w: '0', ieee80211w_max_timeout: '2000', ieee80211w_retry_timeout: '300' });
	});

	t.it('refuses a value that the platform refuses', () => {
		for (let p in [ [ 'time_advertisement', 1, 'not_in_enum' ], [ 'ieee80211w', 3, 'not_in_enum' ], [ 'ocv', 3, 'not_in_enum' ],
		                [ 'ieee80211w_max_timeout', 0, 'out_of_range' ], [ 'ieee80211w_retry_timeout', 0, 'out_of_range' ],
		                [ 'ieee80211w_max_timeout', 4294967296, 'out_of_range' ], [ 'ieee80211w_retry_timeout', 4294967296, 'out_of_range' ],
		                [ 'time_zone', 'UTC', 'invalid_format' ], [ 'time_zone', "UTC0\nssid2=x", 'invalid_format' ] ])
			t.assert_deep_equal(fields(ifaces.patch(box(FULL, {}), ctx, 'w1', { [p[0]]: p[1] })), [ [ p[0], p[2] ] ], sprintf("%J", p));
	});

	t.it('a stored timeout that stops the radio is swept, and the radio does not come on with it', () => {
		let radios = handler.make(widev, { tx });
		for (let f in [ 'ieee80211w_max_timeout', 'ieee80211w_retry_timeout' ])
			for (let v in [ '0', '4294967296' ])
				for (let mode in [ 'ap', 'sta', 'adhoc', 'mesh', 'monitor' ]) {
					let c = box(FULL, { mode, [f]: v });
					c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g' };
					t.assert_deep_equal(map(ifaces.sweep(c), (s) => map(s.errors, (e) => [ e.field, e.code, e.live ])),
					                    [ [ [ f, 'out_of_range', mode != 'monitor' ] ] ], mode);
					t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { ssid: 'other' })), [ [ f, 'out_of_range' ] ], mode);
					t.assert_equal(ifaces.patch(c, ctx, 'w1', { [f]: 4294967295 }).status, 200, mode);
					c._state.uci.wireless.w1[f] = v;
					c._state.uci.wireless.radio0.disabled = '1';
					t.assert_equal(ifaces.sweep(c)[0].errors[0].live, false);
					let r = radios.patch(c, ctx, 'radio0', { disabled: false });
					t.assert_equal(r.status, mode == 'monitor' ? 200 : 422, mode);
				}
	});

	t.it('a hostapd without an option refuses its config, so a write that turns the option on is refused', () => {
		for (let f in WNM) {
			t.assert_deep_equal(fields(ifaces.patch(box(MINI, {}), ctx, 'w1', { [f]: true })), [ [ f, 'conflict' ] ], f);
			t.assert_equal(ifaces.patch(box(FULL, {}), ctx, 'w1', { [f]: true }).status, 200, f);
			t.assert_equal(ifaces.patch(box({}, {}), ctx, 'w1', { [f]: true }).status, 200, f + ' with no hostapd installed');
			t.assert_equal(ifaces.patch(box(MINI, { mode: 'sta' }), ctx, 'w1', { [f]: true }).status, 200, f + ' of a station');
			let c = box(MINI, { [f]: '1' });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200, 'stored ' + f);
			t.assert_equal(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body).status, 200, 'PUT of the read with ' + f);
			t.assert_deep_equal(map(ifaces.sweep(c)[0].errors, (e) => [ e.field, e.code ]), [ [ f, 'conflict' ] ], f);
			for (let was in [ { disabled: '1' }, { mode: null } ])
				t.assert_deep_equal(fields(ifaces.patch(box(MINI, { [f]: '1', ...was }), ctx, 'w1', { mode: 'ap', disabled: false })),
				                    [ [ f, 'conflict' ] ], sprintf("%s %J", f, was));
			t.assert_equal(ifaces.patch(box(MINI, { [f]: '1', disabled: '1' }), ctx, 'w1', { ssid: 'other' }).status, 200, f);
			t.assert_deep_equal(fields(ifaces.patch(box(MINI, { mode: 'sta', [f]: '1' }), ctx, 'w1', { mode: 'ap' })), [ [ f, 'conflict' ] ], f);
		}
	});

	t.it('ocv needs OCV in the daemon of the mode, and 2 needs mode ap', () => {
		for (let p in [ [ 'ap', 'hostapd', 'wpa_supplicant' ], [ 'sta', 'wpa_supplicant', 'hostapd' ],
		                [ 'adhoc', 'wpa_supplicant', 'hostapd' ], [ 'mesh', 'wpa_supplicant', 'hostapd' ] ]) {
			let has = { [p[1]]: [ 'ocv' ], [p[2]]: [] }, lacks = { [p[1]]: [], [p[2]]: [ 'ocv' ] };
			t.assert_equal(ifaces.patch(box(has, { mode: p[0] }), ctx, 'w1', { ocv: 1 }).status, 200, p[0]);
			t.assert_deep_equal(fields(ifaces.patch(box(lacks, { mode: p[0] }), ctx, 'w1', { ocv: 1 })), [ [ 'ocv', 'conflict' ] ], p[0]);
			t.assert_deep_equal(fields(ifaces.patch(box(has, { mode: p[0] }), ctx, 'w1', { ocv: 2 })),
			                    p[0] == 'ap' ? [] : [ [ 'ocv', 'conflict' ] ], p[0]);
		}
		t.assert_equal(ifaces.patch(box(FULL, { mode: 'sta', ocv: '2' }), ctx, 'w1', { ssid: 'other' }).status, 200);
		// ap.uc writes the option only from WPA2 up.
		let c = box(MINI, { ocv: '1' });
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { encryption: 'psk2', key: 'correcthorse' })), [ [ 'ocv', 'conflict' ] ]);
	});

	t.it('ocv needs management frame protection in wpa_supplicant', () => {
		for (let mode in [ 'sta', 'adhoc' ])
			for (let encryption in [ 'none', 'psk2', 'psk-mixed+ccmp', 'wpa2' ]) {
				let sec = { mode, encryption, key: 'correcthorse' };
				let conflict = [ [ 'ocv', 'conflict' ] ];
				t.assert_deep_equal(fields(ifaces.patch(box(FULL, sec), ctx, 'w1', { ocv: 1, ieee80211w: 0 })), conflict, encryption);
				t.assert_deep_equal(fields(ifaces.patch(box(FULL, { ...sec, ieee80211w: '0' }), ctx, 'w1', { ocv: 1 })), conflict, encryption);
				t.assert_deep_equal(fields(ifaces.patch(box(FULL, { ...sec, ocv: '1' }), ctx, 'w1', { ieee80211w: 0 })), conflict, encryption);
				t.assert_equal(ifaces.patch(box(FULL, sec), ctx, 'w1', { ocv: 1 }).status, 200, encryption);
			}
		for (let p in [ [ 'sta', 'sae' ], [ 'sta', 'sae-mixed' ], [ 'ap', 'psk2' ] ])
			t.assert_equal(ifaces.patch(box(FULL, { mode: p[0], encryption: p[1], key: 'correcthorse' }), ctx, 'w1', { ocv: 1, ieee80211w: 0 }).status, 200, p[1]);
	});

	t.it('a radio does not come on with an option that the hostapd lacks, unless its SSID is off', () => {
		let radios = handler.make(widev, { tx });
		for (let p in [ [ MINI, {}, 422 ], [ FULL, {}, 200 ], [ MINI, { disabled: '1' }, 200 ] ]) {
			let c = box(p[0], { bss_transition: '1', ...p[1] });
			c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled: '1' };
			t.assert_equal(ifaces.sweep(c)[0]?.errors?.[0]?.live, p[0] == MINI ? false : null);
			t.assert_equal(radios.patch(c, ctx, 'radio0', { disabled: false }).status, p[2], sprintf("%J", p[1]));
		}
	});

	t.it('an SSID does not move to an enabled radio with an option that stops it', () => {
		for (let p in [ [ 'time_advertisement', '1', MINI ], [ 'ieee80211w', '3', MINI ], [ 'bss_transition', '1', MINI ], [ 'bss_transition', '1', FULL ] ]) {
			let c = box(p[2], { device: 'radio1', [p[0]]: p[1] });
			for (let r in [ 'radio0', 'radio1', 'radio2' ])
				c._state.uci.wireless[r] = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled: (r == 'radio0') ? '0' : '1' };
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: 'radio2' }).status, 200, p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: 'radio0' }).status, (p[2] == FULL) ? 200 : 422, p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: [ 'radio1', 'radio0' ] }).status, (p[2] == FULL) ? 200 : 422, p[0]);
			if (p[2] == FULL) continue;
			c._state.uci.wireless.radio3 = { ...c._state.uci.wireless.radio0 };
			c._state.uci.wireless.w1.device = [ 'radio0', 'radio1' ];
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: 'radio3' }).status, 422, p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: [ 'radio0', 'radio3' ] }).status, 422, p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { device: 'radio0' }).status, 200, p[0]);
			c._state.uci.wireless.w1.device = 'radio0';
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200, p[0]);
		}
	});

	t.it('a stored timeout out of range blocks no write of a disabled SSID, and the write that disables it', () => {
		for (let f in [ 'ieee80211w_max_timeout', 'ieee80211w_retry_timeout' ]) {
			t.assert_equal(ifaces.patch(box(FULL, { [f]: '0' }), ctx, 'w1', { disabled: true }).status, 200, f);
			let c = box(FULL, { [f]: '0', disabled: '1' });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200, f);
			t.assert_deep_equal(map(ifaces.sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]), [ [ f, 'out_of_range', false ] ]);
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { disabled: false })), [ [ f, 'out_of_range' ] ], f);
		}
	});

	t.it('the sweep lists a stored value that stops the radio or hostapd, and a write can leave it', () => {
		for (let p in [ [ 'time_zone', 'UTC', 'invalid_format' ], [ 'time_advertisement', '1', 'not_in_enum' ], [ 'ieee80211w', '3', 'not_in_enum' ], [ 'dynamic_vlan', '3', 'not_in_enum' ] ]) {
			let c = box(FULL, { [p[0]]: p[1] });
			c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g' };
			t.assert_deep_equal(map(ifaces.sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]), [ [ p[0], p[2], true ] ], p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200, p[0]);
			c._state.uci.wireless.w1.disabled = '1';
			t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { disabled: false })), [ [ p[0], p[2] ] ], p[0]);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'third' }).status, 200, p[0]);
			delete c._state.uci.wireless.w1.disabled;
			c._state.uci.wireless.radio0.disabled = '1';
			t.assert_equal(handler.make(widev, { tx }).patch(c, ctx, 'radio0', { disabled: false }).status, 422, p[0]);
		}
	});
});

t.describe('wireless.interfaces 802.1X', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let ctx = { request_id: "01hx0000000000000000000000" };
	let ifaces = handler.make(wiface, { tx });
	const AP = { '.type': 'wifi-iface', '.anonymous': false, device: 'radio0', mode: 'ap', ssid: 'office', encryption: 'wpa2' };
	const STA = { ...AP, mode: 'sta' };
	const AP_VALUES = {
		auth_server: [ '192.0.2.1', '2001:db8::1' ], auth_port: 1645, acct_server: [ '192.0.2.2' ], acct_port: 1646,
		dynamic_vlan: 2, dae_client: '192.0.2.3', dae_port: 3800,
	};
	const AP_SECRETS = { auth_secret: 'radsecret', acct_secret: 'acctsecret', dae_secret: 'daesecret' };
	const STA_VALUES = {
		eap_type: 'ttls', auth: 'PAP', identity: 'router', anonymous_identity: 'anon', ca_cert: '/etc/ssl/ca.crt',
		ca_cert_usesystem: true, client_cert: '/etc/ssl/client.crt', private_key: '/etc/ssl/client.pem',
		subject_match: '/CN=radius', altsubject_match: [ 'DNS:a.example.com', 'DNS:b.example.com' ],
		domain_match: [ 'a.example.com' ], domain_suffix_match: [ 'example.com' ],
	};
	const STA_SECRETS = { password: 'eapsecret', private_key_passwd: 'keysecret' };
	const VALUES = { ...AP_VALUES, ...STA_VALUES };
	const SECRETS = { ...AP_SECRETS, ...STA_SECRETS };
	const STORED = {
		...VALUES, ...SECRETS, auth_port: '1645', acct_server: '192.0.2.2', acct_port: '1646', dynamic_vlan: '2',
		dae_port: '3800', ca_cert_usesystem: '1',
	};
	const STATION = { ...STA, ...STORED };
	const STA_WRITTEN = [ 'identity', 'anonymous_identity', 'password', 'ca_cert', 'client_cert', 'private_key', 'private_key_passwd',
	                      'subject_match', 'altsubject_match', 'domain_match', 'domain_suffix_match' ];
	function box(section, features) {
		return ubus.stub({ features, uci: { wireless: { w1: { ...section } } } });
	}
	function only(o, like) {
		let out = {};
		for (let k in like) if (exists(o, k)) out[k] = o[k];
		return out;
	}
	function chars(n) {
		let s = "";
		for (let i = 0; i < n; i++) s += "a";
		return s;
	}
	let uci = (c) => c._state.uci.wireless.w1;
	let fields = (r) => map(r.body?.errors ?? [], (e) => [ e.field, e.code ]);

	t.it('a create stores each option, and a read gives all but the secrets', () => {
		let c = box(AP);
		let r = ifaces.create(c, ctx, { id: 'w2', device: 'radio0', mode: 'ap', ssid: 'x', encryption: 'wpa2', ...VALUES, ...SECRETS });
		t.assert_equal(r.status, 200, sprintf("%J", r.body));
		t.assert_deep_equal(only(c._state.uci.wireless.w2, STORED), STORED);
		t.assert_deep_equal(only(r.body, VALUES), VALUES);
		for (let s, v in SECRETS) {
			t.assert_false(exists(r.body, s), s);
			t.assert_equal(r.body['has_' + s], true, s);
			t.assert_true(index(sprintf("%J", r.body), v) < 0, s);
		}
	});

	t.it('an unset option reads as what the platform does, and a write stores none of them', () => {
		let c = box({ ...AP, auth_secret: '' });
		let read = ifaces.get_one(c, ctx, 'w1').body;
		for (let k in VALUES)
			t.assert_deep_equal(read[k], { auth_port: 1812, acct_port: 1813, dae_port: 3799, dynamic_vlan: 0, ca_cert_usesystem: false }[k], k);
		for (let s in SECRETS) t.assert_equal(read['has_' + s], false, s);
		c = box(AP);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200);
		t.assert_deep_equal(only(uci(c), STORED), {});
	});

	t.it('reads the servers and the match lists as words, and another text option as its entries joined', () => {
		let read = ifaces.get_one(box({ ...AP, auth_server: '192.0.2.1  192.0.2.2', acct_server: ' 192.0.2.3',
		                                domain_match: "a.example.com\tb.example.com", identity: [ 'a', 'b' ] }), ctx, 'w1').body;
		t.assert_deep_equal(read.auth_server, [ '192.0.2.1', '192.0.2.2' ]);
		t.assert_deep_equal(read.acct_server, [ '192.0.2.3' ]);
		t.assert_deep_equal(read.domain_match, [ 'a.example.com', 'b.example.com' ]);
		t.assert_equal(read.identity, 'a b');
	});

	t.it('a PUT that leaves the secrets out keeps them, and one that leaves the rest out removes it', () => {
		let c = box({ ...AP, ...STORED });
		t.assert_equal(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body).status, 200);
		t.assert_deep_equal(only(uci(c), STORED), STORED);
		t.assert_equal(ifaces.replace(c, ctx, 'w1', { device: 'radio0', mode: 'ap', ssid: 'x', encryption: 'none' }).status, 200);
		t.assert_deep_equal(only(uci(c), STORED), { private_key_passwd: 'keysecret' });
	});

	t.it('a PATCH with null removes each option but a secret, which an empty string removes', () => {
		let c = box({ ...AP, ...STORED, encryption: 'none' });
		let nulls = {};
		for (let k in { ...STA_VALUES, ...SECRETS }) nulls[k] = null;
		t.assert_equal(ifaces.patch(c, ctx, 'w1', nulls).status, 200);
		t.assert_deep_equal(only(uci(c), STA_VALUES), {});
		t.assert_deep_equal(only(uci(c), SECRETS), { ...AP_SECRETS, private_key_passwd: 'keysecret' });
		for (let k in AP_VALUES) nulls[k] = null;
		t.assert_equal(ifaces.patch(c, ctx, 'w1', nulls).status, 200);
		t.assert_deep_equal(only(uci(c), AP_VALUES), {});
		t.assert_deep_equal(only(uci(c), SECRETS), { private_key_passwd: 'keysecret' });
		uci(c).password = 'eapsecret';
		let read = ifaces.patch(c, ctx, 'w1', { password: '', private_key_passwd: '' }).body;
		t.assert_equal(read.has_password, false);
		t.assert_equal(read.has_private_key_passwd, false);
	});

	t.it('a secret does not follow the SSID to another server', () => {
		for (let p in [ [ 'auth_server', 'auth_secret', [ '192.0.2.99' ] ], [ 'auth_server', 'auth_secret', [ '192.0.2.1' ] ],
		                [ 'acct_server', 'acct_secret', [ '192.0.2.99' ] ], [ 'dae_client', 'dae_secret', '192.0.2.99' ] ]) {
			let c = box({ ...AP, ...STORED });
			let r = ifaces.patch(c, ctx, 'w1', { [p[0]]: p[2] });
			t.assert_equal(r.status, 200, sprintf("%J", r.body));
			for (let s in SECRETS) t.assert_equal(uci(c)[s], s == p[1] ? null : SECRETS[s], p[0] + ' ' + s);
			c = box({ ...AP, ...STORED });
			ifaces.patch(c, ctx, 'w1', { [p[0]]: p[2], [p[1]]: 'another' });
			t.assert_equal(uci(c)[p[1]], 'another', p[1]);
			c = box({ ...AP, ...STORED });
			ifaces.patch(c, ctx, 'w1', { [p[0]]: VALUES[p[0]], ssid: 'other' });
			t.assert_equal(uci(c)[p[1]], SECRETS[p[1]], p[0] + ' sent back');
			c = box({ ...AP, ...STORED });
			ifaces.replace(c, ctx, 'w1', { ...ifaces.get_one(c, ctx, 'w1').body, [p[0]]: p[2] });
			t.assert_equal(uci(c)[p[1]], null, 'PUT ' + p[0]);
		}
	});

	t.it('refuses a write that leaves an enabled EAP access point without a RADIUS server', () => {
		let refused = [ [ 'auth_server', 'required' ] ];
		let with_server = { ...AP, auth_server: '192.0.2.1', auth_secret: 's' };
		let patch = (section, body) => fields(ifaces.patch(box(section), ctx, 'w1', body));
		let put = (section, body) => fields(ifaces.replace(box(section), ctx, 'w1', { device: 'radio0', ssid: 'x', ...body }));
		let make = (body) => fields(ifaces.create(box(AP), ctx, { id: 'w2', device: 'radio0', ssid: 'x', key: 'correcthorse', ...body }));

		t.assert_deep_equal(patch(with_server, { auth_server: null }), refused);
		t.assert_deep_equal(patch(with_server, { auth_server: [] }), refused);
		t.assert_deep_equal(patch({ ...STA, eap_type: 'tls' }, { mode: 'ap' }), refused);
		t.assert_deep_equal(patch({ ...AP, encryption: 'none' }, { encryption: 'wpa2', auth_secret: 's' }), refused);
		t.assert_deep_equal(patch({ ...AP, disabled: '1' }, { disabled: false }), refused);
		t.assert_deep_equal(put(with_server, { mode: 'ap', encryption: 'wpa2' }), refused);
		for (let e in [ 'wpa', 'wpa2+ccmp', 'wpa-mixed', 'wpa3', 'wpa3-mixed', 'wpa3-192' ])
			t.assert_deep_equal(make({ mode: 'ap', encryption: e }), refused, e);

		t.assert_deep_equal(make({ mode: 'ap', encryption: 'wpa2', disabled: true }), [], 'disabled');
		t.assert_deep_equal(make({ mode: 'sta', encryption: 'wpa2' }), [], 'a station');
		t.assert_deep_equal(make({ encryption: 'wpa2' }), [], 'no mode');
		t.assert_deep_equal(make({ mode: 'ap', encryption: 'psk2' }), [], 'psk2');
		t.assert_deep_equal(patch(with_server, { ssid: 'other' }), []);
		t.assert_deep_equal(patch(AP, { ssid: 'other' }), [], 'a section that had none');
		t.assert_deep_equal(put(AP, { mode: 'ap', encryption: 'wpa2' }), [], 'a PUT of a section that had none');
		for (let p in [ [ '0', true ], [ '1', false ] ]) {
			let c = box(AP);
			c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled: p[0] };
			t.assert_deep_equal(map(ifaces.sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]), [ [ 'auth_server', 'required', p[1] ] ]);
			if (!p[1]) t.assert_equal(handler.make(widev, { tx }).patch(c, ctx, 'radio0', { disabled: false }).status, 422);
		}
	});

	t.it('an EAP server inside hostapd takes the place of a RADIUS server until a PUT removes it', () => {
		let refused = [ [ 'auth_server', 'required' ] ];
		let local = { ...AP, eap_server: '1' };
		let c = box({ ...local, auth_server: '192.0.2.1' });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { auth_server: null }).status, 200);
		t.assert_deep_equal(ifaces.sweep(c), []);
		t.assert_deep_equal(fields(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body)), refused);
		t.assert_deep_equal(fields(ifaces.patch(box({ ...local, eap_server: '0', auth_server: '192.0.2.1' }), ctx, 'w1', { auth_server: null })), refused);
	});

	t.it('hostapd reads no auth_server beside its own EAP server, and still reads acct_server', () => {
		let local = { ...AP, eap_server: '1', auth_server: 'radius.lan' };
		let c = box(local);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		t.assert_deep_equal(ifaces.sweep(c), []);
		t.assert_deep_equal(fields(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body)), [ [ 'auth_server[0]', 'invalid_format' ] ]);
		t.assert_deep_equal(fields(ifaces.patch(box({ ...local, acct_server: 'radius.lan' }), ctx, 'w1', { hidden: true })), [ [ 'acct_server[0]', 'invalid_format' ] ]);
	});

	t.it('fast transition on an EAP access point needs what wifi-scripts derives the key holders from', () => {
		let ft = { ...AP, auth_server: '192.0.2.1', ieee80211r: '1' }, refused = [ [ 'ieee80211r', 'conflict' ] ];
		t.assert_deep_equal(fields(ifaces.patch(box({ ...ft, auth_secret: 's' }), ctx, 'w1', { auth_server: [ '192.0.2.2' ] })), refused);
		t.assert_deep_equal(fields(ifaces.patch(box({ ...ft, ieee80211r: '0' }), ctx, 'w1', { ieee80211r: true })), refused);
		t.assert_deep_equal(map(ifaces.sweep(box(ft))[0].errors, (e) => [ e.field, e.code ]), refused);
		t.assert_equal(ifaces.patch(box(ft), ctx, 'w1', { hidden: true }).status, 200);
		let holders = { r0kh: [ '02:aa:bb:cc:dd:ee,ap,000102030405060708090a0b0c0d0e0f' ], r1kh: [ '02:aa:bb:cc:dd:ee,02:aa:bb:cc:dd:ee,000102030405060708090a0b0c0d0e0f' ] };
		for (let more in [ { auth_secret: 's' }, { key: 'correcthorse' }, { ft_psk_generate_local: '1' }, { encryption: 'wpa' }, { mode: 'sta' }, holders ]) {
			let r = ifaces.patch(box({ ...ft, ieee80211r: '0', ...more }), ctx, 'w1', { ieee80211r: true });
			t.assert_equal(r.status, 200, sprintf("%J %J", more, r.body));
		}
	});

	t.it('a comment sign counts only in a text that wpa_supplicant reads in quotes', () => {
		t.assert_deep_equal(fields(ifaces.patch(box(STA), ctx, 'w1', { password: 'pa"1#x' })), [ [ 'password', 'invalid_format' ] ]);
		t.assert_equal(ifaces.patch(box(STA), ctx, 'w1', { password: "p\xc3\xa4\"1#x" }).status, 200);
		t.assert_equal(handler.make(widev, { tx }).patch(ubus.stub({ uci: { wireless: {
			radio0: { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled: '1' },
			w1: { ...AP, mode: 'monitor', encryption: 'none', identity: '"#' },
		} } }), ctx, 'radio0', { disabled: false }).status, 200);
	});

	t.it('a stored host name is swept, and neither the SSID nor its radio comes on with it', () => {
		let radios = handler.make(widev, { tx });
		let radio = (c, disabled) => { c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled }; return c; };
		let swept = (c) => map(ifaces.sweep(c), (s) => map(s.errors, (e) => [ e.field, e.code, e.live ]));
		let server = { auth_server: '192.0.2.1', dae_secret: 's' };
		for (let p in [ [ 'auth_server', 'auth_server[0]' ], [ 'acct_server', 'acct_server[0]' ], [ 'dae_client', 'dae_client' ] ]) {
			let f = p[0], at = p[1], bad = { ...AP, ...server, [f]: 'radius.lan' };
			let refused = [ [ at, 'invalid_format' ] ];
			t.assert_deep_equal(swept(radio(box(bad), '0')), [ [ [ at, 'invalid_format', true ] ] ], f);
			t.assert_deep_equal(swept(radio(box(bad), '1')), [ [ [ at, 'invalid_format', false ] ] ], f);
			t.assert_deep_equal(swept(radio(box({ ...bad, mode: 'sta' }), '0')), [], f + ' of a station');
			t.assert_deep_equal(fields(ifaces.patch(box({ ...bad, disabled: '1' }), ctx, 'w1', { disabled: false })), refused, f);
			t.assert_deep_equal(fields(ifaces.patch(box({ ...bad, mode: 'sta' }), ctx, 'w1', { mode: 'ap' })), refused, f);
			t.assert_equal(ifaces.patch(box(bad), ctx, 'w1', { [f]: VALUES[f] }).status, 200, f);
			let r = radios.patch(radio(box(bad), '1'), ctx, 'radio0', { disabled: false });
			t.assert_deep_equal(fields(r), [ [ 'disabled', 'conflict' ] ], f);
			t.assert_true(index(r.body.errors[0].message, at) > 0, r.body.errors[0].message);
		}
		let idle = { ...AP, ...server, dae_client: 'radius.lan' };
		t.assert_deep_equal(swept(radio(box({ ...idle, dae_secret: null }), '0')), [], 'dae_client without its secret');
		t.assert_deep_equal(swept(radio(box({ ...idle, encryption: 'none' }), '0')), [], 'dae_client without EAP');
	});

	const OTHERS = {
		priv_key: [ 'private_key', '/a.pem' ], priv_key_pwd: [ 'private_key_passwd', 'a' ], auth_server_addr: [ 'auth_server', '192.0.2.11' ],
		auth_server_port: [ 'auth_port', '11' ], auth_server_shared_secret: [ 'auth_secret', 'b' ], acct_server_addr: [ 'acct_server', '192.0.2.12' ],
		acct_server_port: [ 'acct_port', '12' ], acct_server_shared_secret: [ 'acct_secret', 'c' ], radius_das_client: [ 'dae_client', '192.0.2.13' ],
		radius_das_port: [ 'dae_port', '13' ], radius_das_secret: [ 'dae_secret', 'd' ],
		assoc_sa_query_max_timeout: [ 'ieee80211w_max_timeout', '14' ], assoc_sa_query_retry_timeout: [ 'ieee80211w_retry_timeout', '15' ],
	};

	t.it('reads an option that uci holds under its other name, and a write of the option removes that name', () => {
		let base = { ...AP, encryption: 'none' };
		for (let other, p in OTHERS) {
			let f = p[0], held = p[1], secret = exists(SECRETS, f);
			let shown = (v) => (type(VALUES[f]) == "array") ? [ v ] : match(v, /^[0-9]+$/) ? +v : v;
			let read = (c) => ifaces.get_one(c, ctx, 'w1').body;
			let c = box({ ...base, [other]: held });
			if (secret) t.assert_true(read(c)['has_' + f], other);
			else t.assert_deep_equal(read(c)[f], shown(held), other);

			t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200, other);
			t.assert_deep_equal([ uci(c)[other], uci(c)[f] ], [ held, null ], other + ' left alone');

			let next = shown(match(held, /^[0-9]+$/) ? '99' : '192.0.2.99');
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { [f]: next }).status, 200, other);
			t.assert_deep_equal([ uci(c)[other], uci(c)[f] ], [ null, match(held, /^[0-9]+$/) ? '99' : '192.0.2.99' ], other + ' written');

			c = box({ ...base, [other]: held });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { [f]: secret ? '' : null }).status, 200, other);
			t.assert_equal(uci(c)[other], null, other + ' cleared');

			c = box({ ...base, [other]: held });
			t.assert_equal(ifaces.replace(c, ctx, 'w1', read(c)).status, 200, other);
			t.assert_deep_equal([ uci(c)[other], uci(c)[f] ], [ null, held ], other + ' after a PUT of the read');
		}
	});

	t.it('a stored secret that wpa_supplicant misreads blocks no other write under its other name either', () => {
		let c = box({ ...STA, priv_key_pwd: 'a"#b' });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		let errs = ifaces.sweep(c)[0].errors;
		t.assert_deep_equal(map(errs, (e) => [ e.field, e.code ]), [ [ 'private_key_passwd', 'invalid_format' ] ]);
		t.assert_true(index(errs[0].message, 'a"#b') < 0);
	});

	t.it('with both names stored, reads the one that validate.uc takes', () => {
		let c = box({ ...STA, private_key: '/luci.pem', priv_key: '/alias.pem', auth_port: '1', auth_server_port: '2' });
		let read = ifaces.get_one(c, ctx, 'w1').body;
		t.assert_deep_equal([ read.private_key, read.auth_port ], [ '/alias.pem', 1 ]);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		t.assert_deep_equal([ uci(c).private_key, uci(c).priv_key ], [ '/luci.pem', '/alias.pem' ]);
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { private_key: '/alias.pem' }).status, 200);
		t.assert_deep_equal([ uci(c).private_key, uci(c).priv_key ], [ '/alias.pem', null ]);
		c = box({ ...STA, private_key: '/luci.pem', priv_key: '/alias.pem' });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { private_key: null }).status, 200);
		t.assert_deep_equal([ uci(c).private_key, uci(c).priv_key ], [ null, null ]);
	});

	t.it('a new server does not get a secret that is stored under its other name', () => {
		let c = box({ ...AP, auth_server_addr: '192.0.2.1', auth_server_shared_secret: 'radsecret' });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { auth_server: [ '192.0.2.99' ] }).status, 200);
		t.assert_deep_equal([ uci(c).auth_secret, uci(c).auth_server_shared_secret, uci(c).auth_server_addr ], [ null, null, null ]);
	});

	t.it('a radio does not come on with a value that is stored under its other name', () => {
		let c = box({ ...AP, auth_server: '192.0.2.1', radius_das_client: 'radius.lan', radius_das_secret: 's' });
		c._state.uci.wireless.radio0 = { '.type': 'wifi-device', '.anonymous': false, type: 'mac80211', band: '2g', disabled: '1' };
		t.assert_equal(handler.make(widev, { tx }).patch(c, ctx, 'radio0', { disabled: false }).status, 422);
	});

	t.it('a password that is stored beside another encryption goes to no server when EAP comes on', () => {
		for (let e in [ 'none', 'psk2', 'sae' ]) {
			let c = box({ ...STATION, encryption: e, key: 'correcthorse' });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { encryption: 'wpa2' }).status, 200, e);
			t.assert_equal(uci(c).password, null, e);
			c = box({ ...STATION, encryption: e, key: 'correcthorse' });
			t.assert_equal(ifaces.replace(c, ctx, 'w1', { ...ifaces.get_one(c, ctx, 'w1').body, encryption: 'wpa3' }).status, 200, e);
			t.assert_equal(uci(c).password, null, 'PUT ' + e);
			c = box({ ...STATION, encryption: e, key: 'correcthorse' });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { encryption: 'wpa2', password: 'another' }).status, 200, e);
			t.assert_equal(uci(c).password, 'another', e);
		}
		let c = box({ ...STATION, encryption: null });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { encryption: 'wpa2' }).status, 200);
		t.assert_equal(uci(c).password, null, 'no stored encryption');
	});

	const MOVES = {
		mode: 'adhoc',
		ssid: 'other', eap_type: 'peap', auth: 'EAP-GTC', identity: 'x@other.example', anonymous_identity: 'y@other.example',
		ca_cert: '/etc/ssl/other.crt', ca_cert_usesystem: false, subject_match: '/CN=other', altsubject_match: [ 'DNS:a.example.com' ],
		domain_match: [ 'a.example.com', 'other.example' ], domain_suffix_match: [ 'example' ],
	};

	t.it('the password of a station does not follow it to another server', () => {
		let bare = handler.make(wiface, { tx: { ...tx, bare: true } });
		for (let f, v in MOVES) {
			let change = { [f]: v };
			for (let p in [ [ 'PATCH', (c, b) => ifaces.patch(c, ctx, 'w1', b) ],
			                [ 'PUT', (c, b) => ifaces.replace(c, ctx, 'w1', { ...ifaces.get_one(c, ctx, 'w1').body, ...b }) ],
			                [ 'JSON Patch', (c, b) => ifaces.patch(c, { ...ctx, json_patch: true }, 'w1',
			                    map(keys(b), (k) => ({ op: 'add', path: '/' + k, value: b[k] }))) ],
			                [ 'batch', (c, b) => bare.patch(c, { ...ctx, kernel_sink: [], batch_writes: true }, 'w1', b) ] ]) {
				let what = p[0] + ' ' + f;
				let c = box(STATION);
				let r = p[1](c, change);
				t.assert_equal(r.status, 200, sprintf("%s %J", what, r.body));
				t.assert_equal(r.body.has_password, false, what);
				t.assert_deep_equal(only(uci(c), SECRETS), { ...AP_SECRETS, private_key_passwd: 'keysecret' }, what);
				c = box(STATION);
				t.assert_equal(p[1](c, { ...change, password: 'another' }).status, 200, what);
				t.assert_equal(uci(c).password, 'another', what);
				c = box(STATION);
				t.assert_equal(p[1](c, { [f]: ifaces.get_one(c, ctx, 'w1').body[f], hidden: true }).status, 200, what);
				t.assert_equal(uci(c).password, 'eapsecret', what + ' sent back');
			}
			let c = box(STATION);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { [f]: null }).status, 200, f);
			t.assert_equal(uci(c).password, null, f + ' null');
			c = box({ ...STA, password: 'eapsecret' });
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { [f]: f == 'ca_cert_usesystem' ? true : v }).status, 200, f);
			t.assert_equal(uci(c).password, null, f + ' set for the first time');
		}
	});

	t.it('a change that moves the password to no other server keeps it', () => {
		for (let b in [ { hidden: true }, { device: 'radio1' }, { network: 'lan' }, { disabled: true }, { encryption: 'wpa3' }, { encryption: 'psk2', key: 'correcthorse' },
		                { client_cert: '/etc/ssl/new.crt' }, { private_key: '/etc/ssl/new.pem' }, { ieee80211w: 2 } ]) {
			let c = box(STATION);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', b).status, 200, sprintf("%J", b));
			t.assert_equal(uci(c).password, 'eapsecret', sprintf("%J", b));
		}
	});

	t.it('an option stored in another form, or left unset, is no change of the server', () => {
		let c = box({ ...STATION, domain_match: 'a.example.com b.example.com', altsubject_match: 'DNS:a.example.com', ca_cert_usesystem: 'on' });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { domain_match: [ 'a.example.com', 'b.example.com' ],
		                                            altsubject_match: [ 'DNS:a.example.com' ], ca_cert_usesystem: false }).status, 200);
		t.assert_equal(uci(c).password, 'eapsecret');

		let plain = { device: 'radio0', mode: 'sta', ssid: 'office', encryption: 'wpa2' };
		for (let b in [ {}, { ca_cert: null, ca_cert_usesystem: null, domain_match: null }, { ca_cert: '', domain_match: [] } ]) {
			c = box({ ...STA, password: 'eapsecret' });
			t.assert_equal(ifaces.replace(c, ctx, 'w1', { ...plain, ...b }).status, 200);
			t.assert_equal(uci(c).password, 'eapsecret', sprintf("PUT %J", b));
			t.assert_equal(ifaces.patch(c, ctx, 'w1', b).status, 200);
			t.assert_equal(uci(c).password, 'eapsecret', sprintf("PATCH %J", b));
		}
		c = box({ ...STATION });
		t.assert_equal(ifaces.replace(c, ctx, 'w1', { ...ifaces.get_one(c, ctx, 'w1').body, ca_cert_usesystem: null }).status, 200);
		t.assert_equal(uci(c).password, null, 'a PUT that unsets ca_cert_usesystem');
	});

	t.it('an EAP encryption needs no key with the RADIUS secret of an access point or the method of a station', () => {
		let make = (body) => fields(ifaces.create(box(AP), ctx, { id: 'w2', device: 'radio0', ssid: 'x', encryption: 'wpa2', ...body }));
		let refused = [ [ 'key', 'required' ] ];
		t.assert_deep_equal(make({ mode: 'ap', auth_server: [ '192.0.2.1' ], auth_secret: 's' }), []);
		t.assert_deep_equal(make({ auth_server: [ '192.0.2.1' ], auth_secret: 's' }), []);
		t.assert_deep_equal(make({ mode: 'sta', eap_type: 'tls' }), []);
		t.assert_deep_equal(make({ mode: 'ap', auth_server: [ '192.0.2.1' ] }), refused);
		t.assert_deep_equal(make({ mode: 'ap', auth_server: [ '192.0.2.1' ], eap_type: 'tls' }), refused);
		t.assert_deep_equal(make({ mode: 'sta', auth_secret: 's' }), refused);
		t.assert_deep_equal(make({ mode: 'ap', encryption: 'psk2', auth_secret: 's' }), refused);
	});

	t.it('refuses a value that hostapd refuses', () => {
		for (let p in [ [ 'auth_server', [ '192.0.2.1', 'radius.lan' ], 'auth_server[1]', 'invalid_format' ],
		                [ 'acct_server', [ "192.0.2.1 x" ], 'acct_server[0]', 'invalid_format' ],
		                [ 'auth_server', "192.0.2.1", 'auth_server', 'invalid_type' ],
		                [ 'dae_client', '192.0.2.1 secret', 'dae_client', 'invalid_format' ],
		                [ 'dae_client', 'radius.lan', 'dae_client', 'invalid_format' ],
		                [ 'auth_port', 0, 'auth_port', 'out_of_range' ], [ 'acct_port', 65536, 'acct_port', 'out_of_range' ],
		                [ 'dae_port', 0, 'dae_port', 'out_of_range' ], [ 'dynamic_vlan', 3, 'dynamic_vlan', 'not_in_enum' ],
		                [ 'eap_type', 'pwd', 'eap_type', 'not_in_enum' ], [ 'auth', 'MSCHAPV2" x="', 'auth', 'not_in_enum' ] ])
			t.assert_deep_equal(fields(ifaces.patch(box(AP), ctx, 'w1', { [p[0]]: p[1] })), [ [ p[2], p[3] ] ], sprintf("%J", p));
		for (let s in AP_SECRETS) {
			t.assert_deep_equal(fields(ifaces.patch(box(AP), ctx, 'w1', { [s]: chars(1025) })), [ [ s, 'out_of_range' ] ], s);
			t.assert_deep_equal(fields(ifaces.patch(box(AP), ctx, 'w1', { [s]: "x\nssid2=y" })), [ [ s, 'invalid_format' ] ], s);
			t.assert_equal(ifaces.patch(box(AP), ctx, 'w1', { [s]: 'a"b # c' }).status, 200, s);
		}
	});

	t.it('refuses a station text that wpa_supplicant misreads, and names no secret in the message', () => {
		for (let f in STA_WRITTEN) {
			let as = (v) => type(STORED[f]) == "array" ? [ v ] : v;
			let write = (v) => ifaces.patch(box(STA), ctx, 'w1', { [f]: as(v) });
			let r = write('se"cr#et');
			t.assert_deep_equal(fields(r), [ [ f, 'invalid_format' ] ], f);
			t.assert_true(index(sprintf("%J", r.body), 'cr#et') < 0, f);
			t.assert_deep_equal(fields(write(chars(513))), [ [ f, 'out_of_range' ] ], f);
			t.assert_equal(write(chars(512)).status, 200, f);
			t.assert_equal(write('a#b"c"').status, 200, f);
		}
		t.assert_deep_equal(fields(ifaces.patch(box(STA), ctx, 'w1', { domain_match: [ 'a"', 'b#' ] })), [ [ 'domain_match', 'invalid_format' ] ]);
	});

	t.it('a daemon without EAP refuses its config, so a write that sets a field of it is refused', () => {
		const SMALL = { hostapd: [ 'sae' ], wpa_supplicant: [ 'sae' ] };
		const FULL = { hostapd: [ 'eap' ], wpa_supplicant: [ 'eap' ] };
		for (let f in [ 'auth_server', 'acct_server', ...STA_WRITTEN ]) {
			let v = (type(STORED[f]) == "array") ? STORED[f] : VALUES[f] ?? STORED[f];
			let base = (f in STA_WRITTEN) ? STA : AP, other = (f in STA_WRITTEN) ? AP : STA;
			t.assert_deep_equal(fields(ifaces.patch(box(base, SMALL), ctx, 'w1', { [f]: v })), [ [ f, 'conflict' ] ], f);
			t.assert_equal(ifaces.patch(box(base, FULL), ctx, 'w1', { [f]: v }).status, 200, f);
			t.assert_equal(ifaces.patch(box(other, SMALL), ctx, 'w1', { [f]: v }).status, 200, f + ' in the other mode');
			let c = box({ ...base, [f]: STORED[f] }, SMALL);
			t.assert_equal(ifaces.patch(c, ctx, 'w1', { ssid: 'other' }).status, 200, 'stored ' + f);
			t.assert_equal(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body).status, 200, 'PUT of the read with ' + f);
			t.assert_deep_equal(map(filter(ifaces.sweep(box({ ...base, [f]: STORED[f] }, SMALL))[0].errors, (e) => e.code != 'required'), (e) => [ e.field, e.code ]), [ [ f, 'conflict' ] ], f);
			t.assert_deep_equal(fields(ifaces.patch(box({ ...base, [f]: STORED[f], auth_server: '192.0.2.1', disabled: '1' }, SMALL), ctx, 'w1', { disabled: false })),
			                    (base == AP && f != 'auth_server') ? [ [ 'auth_server', 'conflict' ], [ f, 'conflict' ] ] : [ [ f, 'conflict' ] ], f);
		}
	});

	t.it('a stored value that the daemon refuses blocks no other write, and another bad value is refused', () => {
		let c = box({ ...STA, auth_server: 'radius.lan', password: 'a"#b', dae_secret: chars(1025) });
		t.assert_equal(ifaces.patch(c, ctx, 'w1', { hidden: true }).status, 200);
		t.assert_equal(ifaces.replace(c, ctx, 'w1', ifaces.get_one(c, ctx, 'w1').body).status, 200);
		t.assert_equal(uci(c).password, 'a"#b');
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { auth_server: [ 'radius2.lan' ] })), [ [ 'auth_server[0]', 'invalid_format' ] ]);
		t.assert_deep_equal(fields(ifaces.patch(c, ctx, 'w1', { password: 'c"#d' })), [ [ 'password', 'invalid_format' ] ]);
	});
});
