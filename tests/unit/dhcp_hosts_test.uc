let t = require('harness');
let ubus = require('bus');
let hosts = loadfile('src/resources/dhcp.hosts.uc')();

t.describe('dhcp.hosts contract', () => {
	t.it('declares package, type, and reload services', () => {
		t.assert_equal(hosts.package, "dhcp");
		t.assert_equal(hosts.type, "host");
		t.assert_equal(hosts.reload, null);
		t.assert_deep_equal(hosts.reload_if_running, ["dnsmasq", "odhcpd", "unbound"]);
	});
});

t.describe('dhcp.hosts.fromUci', () => {
	t.it('renders a named section as managed', () => {
		let r = hosts.fromUci({
			'.name': 'h_01hx', '.anonymous': false, '.type': 'host',
			name: 'printer', mac: 'aa:bb:cc:dd:ee:ff', ip: '192.168.1.50',
		});
		t.assert_equal(r.id, 'h_01hx');
		t.assert_true(r.managed);
		t.assert_equal(r.name, 'printer');
		t.assert_deep_equal(r.macs, ['aa:bb:cc:dd:ee:ff']);
		t.assert_equal(r.ip, '192.168.1.50');
	});

	t.it('renders an anonymous section as unmanaged', () => {
		let r = hosts.fromUci({
			'.name': 'cfg00', '.anonymous': true, '.type': 'host',
			mac: 'aa:bb:cc:dd:ee:ff', ip: '10.0.0.5',
		});
		t.assert_false(r.managed);
	});

	t.it('normalizes dns to a boolean', () => {
		let on = hosts.fromUci({ '.name': 'h1', '.anonymous': false, '.type': 'host', dns: '1' });
		let off = hosts.fromUci({ '.name': 'h2', '.anonymous': false, '.type': 'host', dns: '0' });
		t.assert_true(on.dns);
		t.assert_false(off.dns);
	});
});

t.describe('dhcp.hosts.toUci', () => {
	t.it('emits the standard host options', () => {
		let u = hosts.toUci({
			name: 'router', macs: ['00:11:22:33:44:55'],
			ip: '192.168.1.1', leasetime: '12h', dns: true,
		});
		t.assert_equal(u.name, 'router');
		t.assert_equal(u.mac, '00:11:22:33:44:55');
		t.assert_equal(u.ip, '192.168.1.1');
		t.assert_equal(u.leasetime, '12h');
		t.assert_equal(u.dns, '1');
	});

	t.it('omits absent fields', () => {
		let u = hosts.toUci({ macs: ['00:11:22:33:44:55'], ip: '10.0.0.1' });
		t.assert_equal(u.leasetime, null);
		t.assert_equal(u.tag, null);
		t.assert_equal(u.dns, null);
	});
});

t.describe('dhcp.hosts.validate', () => {
	t.it('rejects an entry with neither mac nor duid (no identifier)', () => {
		let errs = hosts.validate({ ip: '10.0.0.1' }, null);
		let me = filter(errs, function(e) { return e.field == "macs" && e.code == "required"; });
		t.assert_equal(length(me), 1);
	});

	t.it('accepts a DNS-only entry: mac + name, no ip', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], name: 'host.lan' }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('rejects malformed mac', () => {
		let errs = hosts.validate({ macs: ['not-a-mac'], ip: '10.0.0.1' }, null);
		let me_errs = filter(errs, function(e) { return e.field == "macs[0]"; });
		t.assert_equal(me_errs[0].code, 'invalid_format');
	});

	t.it('accepts a valid MAC', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1' }, null);
		t.assert_equal(length(errs), 0);
	});

	// dnsmasq's parse_hex takes `*` for a whole octet only, and LuCI's isValidMAC the same.
	t.it('accepts a * octet, which dnsmasq and LuCI take, and refuses one mixed with a digit', () => {
		for (let m in [ '00:11:22:33:44:*', '*:*:*:*:*:*', 'AA:*:cc:dd:ee:ff' ])
			t.assert_deep_equal(hosts.validate({ macs: [ m ], ip: '10.0.0.1' }, null), [], m);
		for (let m in [ '00:11:22:33:44:5*', '00:11:22:33:44:**', '00:11:22:33:44', '00:11:22:33:44:*:66' ])
			t.assert_deep_equal(map(hosts.validate({ macs: [ m ], ip: '10.0.0.1' }, null), (e) => [ e.field, e.code ]),
			                    [ [ 'macs[0]', 'invalid_format' ] ], m);
	});

	// The index has to be the loop counter, not a constant. Every other case here puts the
	// bad entry first, which a hardcoded `macs[0]` would satisfy, so a caller fixing the
	// address the error named would have been editing the wrong list entry.
	t.it('reports a bad mac against its own index, not the first', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff', 'not-a-mac'], ip: '10.0.0.1' }, null);
		let bad = filter(errs, function(e) { return e.code == 'invalid_format'; });
		t.assert_equal(length(bad), 1);
		t.assert_equal(bad[0].field, 'macs[1]');
	});

	t.it('rejects a hostid that is not an IPv6 suffix, and accepts one that is', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], hostid: 'nonsense' }, null);
		let he = filter(errs, function(e) { return e.field == 'hostid'; });
		t.assert_equal(he[0].code, 'invalid_format');
		t.assert_equal(length(hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], hostid: '::abcd' }, null)), 0);
	});

	// duid is the DHCPv6 half of the identifier rule. Only its absence was covered, so the
	// rule read as "macs required" from the tests alone.
	t.it('accepts a duid-only reservation, with no macs at all', () => {
		let errs = hosts.validate({ duid: '00:01:00:01:24:24:24:24:aa:bb:cc:dd:ee:ff',
		                            ip: '2001:db8::42' }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('rejects a duid that is not hex', () => {
		let errs = hosts.validate({ duid: 'not-hex', ip: '10.0.0.1' }, null);
		let de = filter(errs, function(e) { return e.field == 'duid'; });
		t.assert_equal(de[0].code, 'invalid_format');
	});

	// The only rule here that needs a bus, which is why it is also the only one whose
	// deletion left no trace in the remaining cases. `instance` names the dnsmasq process,
	// and a `config dhcp` section name is a different thing that reads plausibly.
	t.it('cross-refs instance against dnsmasq sections, not against dhcp servers', () => {
		let conn = ubus.stub({ uci: { dhcp: {
			main_dnsmasq: { '.type': 'dnsmasq' },
			lan_server:   { '.type': 'dhcp', interface: 'lan' },
		}}});
		let host = { macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1' };
		let ok = filter(hosts.validate({ ...host, instance: 'main_dnsmasq' }, conn),
		                function(e) { return e.field == 'instance'; });
		t.assert_equal(length(ok), 0);
		let wrong = filter(hosts.validate({ ...host, instance: 'lan_server' }, conn),
		                   function(e) { return e.field == 'instance'; });
		t.assert_equal(wrong[0].code, 'conflict');
	});

	t.it('reads a stored list of instances as dnsmasq.init does, so a list of two names no section', () => {
		let conn = ubus.stub({ uci: { dhcp: { main: { '.type': 'dnsmasq' }, guest: { '.type': 'dnsmasq' } } } });
		let read = (instance) => hosts.fromUci({ '.name': 'h', '.anonymous': false, '.type': 'host', instance }).instance;
		t.assert_equal(read([ 'main' ]), 'main');
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1', instance: read([ 'main', 'guest' ]) }, conn);
		t.assert_equal(filter(errs, (e) => e.field == 'instance')[0]?.code, 'conflict');
	});

	t.it('rejects malformed IPv4', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '999.0.0.1' }, null);
		let ip_errs = filter(errs, function(e) { return e.field == "ip"; });
		t.assert_equal(ip_errs[0].code, 'invalid_format');
	});

	t.it('accepts an IPv6 address', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: 'fd00::1' }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('rejects bad leasetime', () => {
		let errs = hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1', leasetime: 'forever' }, null);
		let le = filter(errs, function(e) { return e.field == "leasetime"; });
		t.assert_equal(le[0].code, 'invalid_format');
	});

	t.it('accepts valid leasetime formats', () => {
		t.assert_equal(length(hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1', leasetime: '12h' }, null)), 0);
		t.assert_equal(length(hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1', leasetime: '1d' }, null)), 0);
		t.assert_equal(length(hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1', leasetime: '3600' }, null)), 0);
	});
});

// name, tag and dns were written by toUci but absent from schema_properties, so the
// central type gate never saw them: `dns: "0"` was a truthy string in ucode and wrote
// dns=1, the inverse of the request. These assert the gate now covers them.
t.describe('dhcp.hosts central type gate covers name, tag and dns', () => {
	let handler = require('handler');
	function types(body) { return handler.check_schema_types(hosts.schema_properties, body); }
	function has(errs, field, code) {
		for (let e in errs) if (e.field == field && e.code == code) return true;
		return false;
	}

	// The inverted write: a string "0" asked for dns off and got dns=1.
	t.it('rejects a stringly-typed dns instead of coercing it', () => {
		t.assert_true(has(types({ dns: "0" }), "dns", "invalid_type"));
	});

	t.it('still accepts a real boolean dns', () => {
		t.assert_equal(length(types({ dns: false })), 0);
		t.assert_equal(length(types({ dns: true })), 0);
	});

	t.it('rejects a non-string name', () => {
		t.assert_true(has(types({ name: 123 }), "name", "invalid_type"));
	});

	t.it('accepts the null and string forms name declares', () => {
		t.assert_equal(length(types({ name: "host.lan" })), 0);
		t.assert_equal(length(types({ name: null })), 0);
	});

	// The space-separated string was accepted only because the 2.4.1 spec declared one.
	// v3 drops it: the field is an array in both directions.
	t.it('accepts an array or null, and refuses the string form', () => {
		t.assert_equal(length(types({ tag: ["a", "b"] })), 0);
		t.assert_equal(length(types({ tag: null })), 0);
		t.assert_equal(length(types({ tag: "a b" })), 1);
	});

	// Undeclared meant unchecked, and unchecked meant an object reached toUci and
	// was handed to uci as an option value.
	t.it('rejects shapes uci cannot hold', () => {
		t.assert_true(has(types({ tag: 123 }), "tag", "invalid_type"));
		t.assert_true(has(types({ tag: { a: 1 } }), "tag", "invalid_type"));
	});

	t.it('rejects a non-string inside the list', () => {
		t.assert_true(has(types({ tag: ["ok", 7] }), "tag[1]", "invalid_type"));
	});
});

// Writes persist the shape they were given. Normalizing a scalar into a list would
// make a body written back unchanged come back changed, which is the one thing the
// read-honesty property forbids; v3 reconciles the shapes on the read side instead.
t.describe('dhcp.hosts tag write shape', () => {
	t.it('keeps an array an array, so uci gets a list', () => {
		let u = hosts.toUci({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1',
		                      tag: ['guest', 'iot'] });
		t.assert_equal(type(u.tag), 'array');
		t.assert_equal(u.tag[0], 'guest');
		t.assert_equal(u.tag[1], 'iot');
	});

	t.it('keeps a scalar a scalar, so a verbatim round trip does not rewrite it', () => {
		let u = hosts.toUci({ macs: ['aa:bb:cc:dd:ee:ff'], ip: '10.0.0.1',
		                      tag: 'guest iot' });
		t.assert_equal(type(u.tag), 'string');
		t.assert_equal(u.tag, 'guest iot');
	});
});


// A reservation storing `option tag 'a b'` used to read back as the string "a b" while an
// identical one storing `list tag` read back as ["a","b"]. Same configuration to dnsmasq,
// two shapes on the wire, and a generated client had to handle both to learn one thing.
// The read is settled on the array. A read never touches storage; a write does converge
// it, which the block below covers.
t.describe('dhcp.hosts tag always reads as an array', () => {
	function view(v) {
		let sec = { '.name': 'ht', '.type': 'host', mac: '00:11:22:33:44:55' };
		if (v != null) sec.tag = v;
		return hosts.fromUci(sec, null);
	}
	t.it('a stored scalar is split the way dnsmasq splits it', () => {
		t.assert_deep_equal(view('a b').tag, ['a', 'b']);
		t.assert_deep_equal(view('  a   b  ').tag, ['a', 'b']);
	});
	t.it('a single tag is still an array', () => {
		t.assert_deep_equal(view('guest').tag, ['guest']);
	});
	t.it('a stored list is unchanged', () => {
		t.assert_deep_equal(view(['x', 'y']).tag, ['x', 'y']);
	});
	// dnsmasq.init reads the tags with config_get and loops over them unquoted, so it sets one tag
	// per word of a list entry too.
	t.it('a list entry, or a value with a tab or a newline, is split into words as dnsmasq.init splits it', () => {
		t.assert_deep_equal(view(['guest iot', 'lab']).tag, ['guest', 'iot', 'lab']);
		t.assert_deep_equal(view('guest\tiot\nlab').tag, ['guest', 'iot', 'lab']);
	});
	t.it('absent stays null, not an empty array', () => {
		t.assert_equal(view(null).tag, null);
	});
	// The view has to survive a round trip even though the storage shape changes: read a
	// scalar, write the array back, read again, and the client sees what it sent.
	t.it('a scalar-stored reservation round-trips at the view level', () => {
		let first = view('a b');
		let second = hosts.fromUci({ '.name': 'ht', '.type': 'host',
		                             ...hosts.toUci(first) }, null);
		t.assert_deep_equal(second.tag, first.tag);
	});
	t.it('a string is still accepted on write, for 2.4.1-era clients', () => {
		t.assert_equal(hosts.toUci({ tag: 'a b' }).tag, 'a b');
	});
});

// Writing the array back converges the storage shape, which is intentional and is the
// half the original design balked at. It is safe because it is invisible on the wire:
// dnsmasq compiles `option tag 'a b'` and `list tag` identically, and the view is stable.
t.describe('dhcp.hosts tag storage converges on write, invisibly', () => {
	t.it('toUci emits the array, which uci stores as a list', () => {
		t.assert_deep_equal(hosts.toUci({ tag: ['guest', 'iot'] }).tag, ['guest', 'iot']);
	});
	t.it('the view is identical before and after that conversion', () => {
		let scalar = hosts.fromUci({ '.name': 'h', '.type': 'host',
		                             mac: '00:11:22:33:44:55', tag: 'guest iot' }, null);
		let listed = hosts.fromUci({ '.name': 'h', '.type': 'host',
		                             mac: '00:11:22:33:44:55', tag: ['guest', 'iot'] }, null);
		t.assert_deep_equal(scalar.tag, listed.tag);
	});
});

// dnsmasq's init script reads match_tag with config_list_foreach, which skips a scalar
// option, so only the list form filters anything; ucode returns the two as array and string.
t.describe('dhcp.hosts match_tag', () => {
	function view(v) {
		let sec = { '.name': 'ht', '.type': 'host', mac: '00:11:22:33:44:55' };
		if (v != null) sec.match_tag = v;
		return hosts.fromUci(sec, null);
	}
	function codes(body) {
		let out = {};
		for (let e in hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ...body }, null))
			out[e.field] = e.code;
		return out;
	}

	t.it('reads the list form, each value as one tag', () => {
		t.assert_deep_equal(view(['ipxe', '!guest']).match_tag, ['ipxe', '!guest']);
		t.assert_deep_equal(view(['x y']).match_tag, ['x y']);
		t.assert_equal(view(null).match_tag, null);
	});

	t.it('reads a scalar as null, since dnsmasq applies no filter for it', () => {
		t.assert_equal(view('ipxe').match_tag, null);
	});

	t.it('writes a list, even of one tag, and leaves an empty one out', () => {
		t.assert_deep_equal(hosts.toUci({ match_tag: ['ipxe'] }).match_tag, ['ipxe']);
		t.assert_equal(exists(hosts.toUci({ match_tag: [] }), 'match_tag'), false);
		t.assert_equal(exists(hosts.toUci({ match_tag: null }), 'match_tag'), false);
	});

	t.it('accepts what dnsmasq reads as a plain tag, a space included', () => {
		t.assert_deep_equal(codes({ match_tag: ['ipxe', '!guest', 'known-othernet', 'my_tag.1', 'x y'] }), {});
	});

	t.it('refuses what dnsmasq reads as syntax', () => {
		for (let v in ['a,b', 'x"y', 'x #y', 'a\nb', '', ' '])
			t.assert_deep_equal(codes({ match_tag: ['ipxe', v] }), { 'match_tag[1]': 'invalid_format' }, v);
	});
});

// name and tag land in the same dhcp-host line as match_tag. Before the shared check, a
// newline in name added a dnsmasq directive of its own, and `tag: ["a,ignore"]` rendered
// `set:a,ignore`, which dnsmasq reads as the host's ignore flag.
t.describe('dhcp.hosts name and tag refuse dnsmasq syntax', () => {
	function codes(body) {
		let out = {};
		for (let e in hosts.validate({ macs: ['aa:bb:cc:dd:ee:ff'], ...body }, null))
			out[e.field] = e.code;
		return out;
	}

	t.it('refuses a name that would inject or break a directive', () => {
		for (let v in ['host1\nlog-queries', 'h1,h2', 'h"1', 'h #1', ' '])
			t.assert_deep_equal(codes({ name: v }), { name: 'invalid_format' }, v);
	});

	t.it('accepts an ordinary name and leaves an empty one alone', () => {
		t.assert_deep_equal(codes({ name: 'printer-1' }), {});
		t.assert_deep_equal(codes({ name: '' }), {});
	});

	t.it('refuses a tag that would set a flag or break the line, in either shape', () => {
		t.assert_deep_equal(codes({ tag: ['guest', 'a,ignore'] }), { 'tag[1]': 'invalid_format' });
		t.assert_deep_equal(codes({ tag: 'guest a,ignore' }), { 'tag[1]': 'invalid_format' });
		t.assert_deep_equal(codes({ tag: ['g"x'] }), { 'tag[0]': 'invalid_format' });
	});

	t.it('accepts ordinary tags in either shape', () => {
		t.assert_deep_equal(codes({ tag: ['guest', 'iot'] }), {});
		t.assert_deep_equal(codes({ tag: 'guest iot' }), {});
	});
});

// dnsmasq refuses to start when two dhcp-host entries share an IP, so the second reservation
// used to answer 200 and take DNS down with it. Several NICs on one host is one reservation
// with several `macs`, which dnsmasq accepts, so nothing legitimate needs two on one address.
t.describe('dhcp/hosts refuses a reservation IP another host already holds', () => {
	let ubus2 = require('bus');
	let handler2 = require('handler');
	let fx2 = require('resource_fixtures');
	let hosts2 = loadfile('src/resources/dhcp.hosts.uc')();
	function tx2() {
		return { acquire: function() { return {}; }, release: function() {},
		         reload: function() { return null; }, check_services: function() { return null; },
		         wg_apply: function() { return null; }, wg_reconcile: function() { return null; } };
	}
	function c2() { return { request_id: "01hx0000000000000000000000" }; }
	function box() {
		let u = fx2.world();
		u.dhcp = u.dhcp ?? {};
		u.dhcp.taken = { '.anonymous': false, '.type': 'host', name: 'taken',
		                 mac: 'aa:00:00:00:00:01', ip: '192.168.1.91' };
		return ubus2.stub({ uci: u });
	}
	let h2 = handler2.make(hosts2, { tx: tx2() });

	t.it('refuses a second reservation on the same address', () => {
		let c = box();
		let r = h2.create(c, c2(), { id: 'other', name: 'other',
		                             macs: ['aa:00:00:00:00:09'], ip: '192.168.1.91' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'ip');
		t.assert_equal(r.body.errors[0].code, 'conflict');
		t.assert_equal(c._state.uci.dhcp.other, null);
	});

	t.it('accepts a different address', () => {
		let c = box();
		let r = h2.create(c, c2(), { id: 'other', name: 'other',
		                             macs: ['aa:00:00:00:00:09'], ip: '192.168.1.92' });
		t.assert_equal(r.status, 200);
	});

	// The multi-NIC shape, which is one reservation rather than two on one address.
	t.it('accepts several macs on one reservation', () => {
		let c = box();
		let r = h2.create(c, c2(), { id: 'multi', name: 'multi',
		                             macs: ['aa:00:00:00:00:07', 'aa:00:00:00:00:08'],
		                             ip: '192.168.1.93' });
		t.assert_equal(r.status, 200);
	});

	// A reservation with no address cannot collide, and several are normal.
	t.it('leaves address-less reservations alone', () => {
		let c = box();
		t.assert_equal(h2.create(c, c2(), { id: 'n1', name: 'n1',
		                                    macs: ['aa:00:00:00:00:0a'] }).status, 200);
		t.assert_equal(h2.create(c, c2(), { id: 'n2', name: 'n2',
		                                    macs: ['aa:00:00:00:00:0b'] }).status, 200);
	});
});

// dnsmasq.init joins the entries of `mac` and splits them into words. A read of an option, or of a
// list entry, of several MACs as one entry broke the MAC check, so every write to the host answered
// 422 on macs[0].
t.describe('dhcp/hosts macs of several words in one value', () => {
	let handler = require('handler');
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(hosts, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	const TWO = '00:11:22:33:44:55 00:11:22:33:44:66';
	let stored = (mac) => ubus.stub({ uci: { dhcp: { h1: { '.type': 'host', '.anonymous': false, name: 'pc',
	                                                       ip: '192.168.1.50', mac: mac } } } });

	t.it('reads an option or a list entry as its words, and a PUT of the read stores them as a list', () => {
		for (let mac in [ TWO, [ TWO ] ]) {
			let c = stored(mac);
			let body = h.get_one(c, ctx, 'h1').body;
			t.assert_deep_equal(body.macs, [ '00:11:22:33:44:55', '00:11:22:33:44:66' ], sprintf("%J", mac));
			delete body.runtime;
			t.assert_equal(h.replace(c, ctx, 'h1', body).status, 200, sprintf("%J", mac));
			t.assert_deep_equal(c._state.uci.dhcp.h1.mac, [ '00:11:22:33:44:55', '00:11:22:33:44:66' ]);
		}
	});

	t.it('takes a PATCH of another field and keeps the option', () => {
		let c = stored(TWO);
		t.assert_equal(h.patch(c, ctx, 'h1', { leasetime: '24h' }).status, 200);
		t.assert_equal(c._state.uci.dhcp.h1.mac, TWO);
	});
});

t.describe('dhcp/hosts tag of several words in one list entry', () => {
	let handler = require('handler');
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(hosts, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };

	t.it('reads the entry as its words, and a PUT of the read stores the tags that dnsmasq set', () => {
		let c = ubus.stub({ uci: { dhcp: { h1: { '.type': 'host', '.anonymous': false, mac: '00:11:22:33:44:55',
		                                         ip: '192.168.1.50', tag: [ 'guest iot' ] } } } });
		let body = h.get_one(c, ctx, 'h1').body;
		t.assert_deep_equal(body.tag, [ 'guest', 'iot' ]);
		delete body.runtime;
		t.assert_equal(h.replace(c, ctx, 'h1', body).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.h1.tag, [ 'guest', 'iot' ]);
	});

	// Read whole, an entry with a tab failed the control-character rule, so every write answered 422.
	t.it('takes a PATCH of another field of a host whose tag entry holds a tab, and keeps the entry', () => {
		let c = ubus.stub({ uci: { dhcp: { h1: { '.type': 'host', '.anonymous': false, mac: '00:11:22:33:44:55',
		                                         ip: '192.168.1.50', tag: [ 'guest\tiot' ] } } } });
		t.assert_equal(h.patch(c, ctx, 'h1', { leasetime: '24h' }).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.h1.tag, [ 'guest\tiot' ]);
	});
});

t.describe('dhcp/hosts refuses a final dot in a written name', () => {
	let fx = require('resource_fixtures');
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = require('handler').make(hosts, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	function box(extra) {
		let u = fx.world();
		u.dhcp = { ...(u.dhcp ?? {}), ...(extra ?? {}) };
		return ubus.stub({ uci: u });
	}

	t.it('refuses a name that ends with a dot, from which unbound makes a name that ends with two', () => {
		let r = h.create(box(), ctx, { id: 'h', name: 'nas.lan.', macs: [ 'aa:00:00:00:00:09' ], ip: '192.168.1.92' });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field + ":" + e.code), [ "name:invalid_format" ]);
		t.assert_equal(r.body.errors[0].message, "must not end with a dot");
		t.assert_equal(h.create(box(), ctx, { id: 'h', name: 'nas.lan', macs: [ 'aa:00:00:00:00:09' ], ip: '192.168.1.92' }).status, 200);
	});

	t.it('keeps a stored name with a final dot on a write of another field', () => {
		let c = box({ h: { '.type': 'host', '.anonymous': false, name: 'nas.lan.', mac: 'aa:00:00:00:00:09', ip: '192.168.1.92' } });
		t.assert_equal(h.patch(c, ctx, 'h', { ip: '192.168.1.93' }).status, 200);
		t.assert_equal(c._state.uci.dhcp.h.name, 'nas.lan.');
	});
});
