let t = require('harness');
let handler = require('handler');
let ubus = require('bus');

let zones = loadfile('src/resources/firewall.zones.uc')();
let fw_defaults = loadfile('src/resources/firewall.defaults.uc')();
let redirects = loadfile('src/resources/firewall.redirects.uc')();
let interfaces = loadfile('src/resources/network.interfaces.uc')();

function full_validate(r, body, conn) {
	let out = [];
	for (let e in handler.check_schema_types(handler.request_properties(r.schema_properties), body)) push(out, e);
	for (let e in r.validate(body, conn)) push(out, e);
	return out;
}

t.describe('firewall.zones', () => {
	t.it('contract', () => {
		t.assert_equal(zones.package, "firewall");
		t.assert_equal(zones.type, "zone");
		t.assert_deep_equal(zones.reload, ["firewall"]);
	});

	// fw4 gives a zone without a policy the one of firewall/defaults, so a read that filled one in
	// would claim a policy that fw4 does not apply, and a write of that read would pin it.
	t.it('a policy that the zone does not set reads null, and a write of the read stores none', () => {
		let zh = handler.make(zones, { tx: { acquire: () => ({}), release: () => null,
		                                     reload: () => null, check_services: () => null } });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { firewall: {
			d: { '.type': 'defaults', '.anonymous': true, input: 'ACCEPT', output: 'ACCEPT', forward: 'ACCEPT' },
			z_lan: { '.type': 'zone', '.anonymous': false, name: 'lan', input: 'acc' },
		} } });
		let read = zh.get_one(c, ctx, 'z_lan').body;
		t.assert_equal(read.input, 'ACCEPT');
		t.assert_equal(read.output_policy, null);
		t.assert_equal(read.forward, null);
		delete read.runtime;
		t.assert_equal(zh.replace(c, ctx, 'z_lan', read).status, 200);
		t.assert_equal(c._state.uci.firewall.z_lan.output, null);
		t.assert_equal(c._state.uci.firewall.z_lan.forward, null);
		t.assert_equal(zh.patch(c, ctx, 'z_lan', { input: null }).status, 200);
		t.assert_equal(c._state.uci.firewall.z_lan.input, null);
	});

	// The three carry x-uapi-clear-on-omit, so the Terraform provider leaves a removed attribute
	// out of its PUT, and that has to put the zone back on the policy of firewall/defaults.
	t.it('a PUT that leaves a policy out removes it, and a PATCH that leaves it out keeps it', () => {
		let zh = handler.make(zones, { tx: { acquire: () => ({}), release: () => null,
		                                     reload: () => null, check_services: () => null } });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', '.anonymous': false, name: 'lan',
			         input: 'ACCEPT', output: 'DROP', forward: 'REJECT' },
		} } });
		t.assert_equal(zh.patch(c, ctx, 'z_lan', { masq: true }).status, 200);
		let stored = c._state.uci.firewall.z_lan;
		t.assert_deep_equal([ stored.input, stored.output, stored.forward ], [ 'ACCEPT', 'DROP', 'REJECT' ]);
		t.assert_equal(zh.replace(c, ctx, 'z_lan', { name: 'lan' }).status, 200);
		stored = c._state.uci.firewall.z_lan;
		t.assert_deep_equal([ stored.input, stored.output, stored.forward ], [ null, null, null ]);
		let read = zh.get_one(c, ctx, 'z_lan').body;
		t.assert_deep_equal([ read.input, read.output_policy, read.forward ], [ null, null, null ]);
	});

	t.it('toUci preserves network list', () => {
		let u = zones.toUci({ name: 'lan', input: 'ACCEPT', network: ['lan', 'lan2'] });
		t.assert_deep_equal(u.network, ['lan', 'lan2']);
	});

	t.it('validate rejects missing name', () => {
		let errs = zones.validate({}, null);
		t.assert_true(length(filter(errs, function(e) { return e.field == "name"; })) >= 1);
	});

	t.it('validate rejects bad policy', () => {
		let errs = full_validate(zones, { name: 'lan', input: 'BOGUS' }, null);
		let ie = filter(errs, function(e) { return e.field == "input"; });
		t.assert_equal(ie[0].code, 'not_in_enum');
	});
});

t.describe('firewall.defaults synflood_rate and synflood_burst', () => {
	let read = (opt, v) => fw_defaults.fromUci({ '.name': 'd', [opt]: v })[opt];
	let refused = (v) => map(filter(full_validate(fw_defaults, { synflood_rate: v }, null),
	                                (e) => e.field == "synflood_rate"), (e) => e.code);

	t.it('a rate reads with the unit that fw4 applies', () => {
		t.assert_equal(read('synflood_rate', null), null);
		t.assert_equal(read('synflood_rate', '25'), '25/second');
		t.assert_equal(read('synflood_rate', ' 025 '), '25/second');
		t.assert_equal(read('synflood_rate', '25/second'), '25/second');
		t.assert_equal(read('synflood_rate', '25/s'), '25/second');
		t.assert_equal(read('synflood_rate', '10/min'), '10/minute');
		t.assert_equal(read('synflood_rate', '5/h'), '5/hour');
		t.assert_equal(read('synflood_rate', '1/d'), '1/day');
		t.assert_equal(read('synflood_rate', '! 30/minute'), '30/minute');
		t.assert_equal(read('synflood_rate', '9223372036854775808'), '9223372036854775808/second');
		t.assert_equal(read('synflood_rate', '99999999999999999999999/h'), '18446744073709551615/hour');
	});

	t.it('a rate that fw4 refuses reads null', () => {
		for (let v in [ 'abc', '25/seconds', '25/S', '25 /second', '25/', '/second', '-5', '!' ])
			t.assert_equal(read('synflood_rate', v), null, v);
	});

	t.it('a write takes an integer, a rate per second, or a rate with its whole unit', () => {
		for (let v in [ 25, '25/second', '1/day' ])
			t.assert_deep_equal(refused(v), [], v);
		t.assert_deep_equal(refused(0), [ 'out_of_range' ]);
		for (let v in [ '25/s', '0/minute', '25' ])
			t.assert_deep_equal(refused(v), [ 'invalid_format' ], v);
	});

	// The bounds are those at which nft -f of `limit rate <rate> burst <burst> packets` fails with
	// EOVERFLOW in nft_limit_init. An unset burst is 50, and a burst of 0 is nft's 5.
	t.it('a write refuses a limit that overflows 64 bits in the kernel', () => {
		let overflow = (rate, burst) => map(filter(full_validate(fw_defaults, { synflood_rate: rate, synflood_burst: burst }, null),
		                                           (e) => e.field == "synflood_rate"), (e) => e.code);
		for (let ok in [ [ 1000000000000000, null ], [ 18446744073709551565, null ], [ '18446744073709551610/second', 0 ],
		                 [ '1/minute', 307445734 ], [ '1/day', 213503 ], [ '25/hour', 128102389 ], [ 4294967295, 4294967295 ] ])
			t.assert_deep_equal(overflow(...ok), [], ok);
		for (let bad in [ [ 18446744073709551566, null ], [ '18446744073709551611/second', 0 ],
		                  [ '99999999999999999999999/second', null ], [ '1/minute', 307445735 ],
		                  [ '1/minute', 4294967295 ], [ '1/day', 213504 ], [ '25/hour', 200000000 ] ])
			t.assert_deep_equal(overflow(...bad), [ 'out_of_range' ], bad);
	});

	t.it('the response declares the rate as a string', () => {
		let fs = require('fs');
		let SPEC = json(fs.readfile('build/openapi.json')).components.schemas;
		t.assert_deep_equal(SPEC.FirewallDefaultsResponse.properties.synflood_rate.type, [ 'string', 'null' ]);
		t.assert_deep_equal(SPEC.FirewallDefaultsRequest.properties.synflood_rate.type, [ 'integer', 'string', 'null' ]);
	});

	t.it('a burst reads as fw4 parses it when nft takes the number', () => {
		t.assert_equal(read('synflood_burst', '0x10'), 16);
		t.assert_equal(read('synflood_burst', ' 16'), 16);
		t.assert_equal(read('synflood_burst', '1e3'), 1000);
		for (let v in [ '16.5', 'abc', [ '16' ] ])
			t.assert_equal(read('synflood_burst', v), null, v);
	});
});

// fw4.uc of 25.12.5 throws in parse_defaults on each of these, so it applies no ruleset.
t.describe('firewall.defaults options that fw4 refuses', () => {
	let dh = handler.make_singleton(fw_defaults, { tx: { acquire: () => ({}), release: () => null,
	                                                     reload: () => null, check_services: () => null } });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let box = (opts) => ubus.stub({ uci: { firewall: {
		d: { '.type': 'defaults', '.anonymous': true, input: 'ACCEPT', ...opts },
	} } });
	let codes = (r, field) => map(filter(r.body.errors ?? [], (e) => e.field == field), (e) => e.code);
	const REFUSED = [ { synflood_rate: 'abc' }, { synflood_burst: 'abc' }, { drop_invalid: 'YES' },
	                  { syn_flood: 'maybe' }, { tcp_syncookies: [ '1' ] }, { flow_offloading: 'enabled' },
	                  { flow_offloading_hw: '2' } ];

	t.it('are a live error of the section that blocks a write of another field', () => {
		for (let opts in REFUSED) {
			let opt = keys(opts)[0];
			let swept = dh.sweep(box(opts))[0]?.errors ?? [];
			t.assert_deep_equal(map(swept, (e) => [ e.field, e.code, e.live ]), [ [ opt, "invalid_format", true ] ], opt);
			t.assert_deep_equal(codes(dh.patch(box(opts), ctx, { input: 'DROP' }), opt), [ "invalid_format" ], opt);
		}
	});

	// nft refuses `burst 16.5 packets`, which fw4 renders only while syn_flood is on.
	t.it('a burst that is no integer is an error, live while syn_flood is on', () => {
		for (let on in [ '1', '0' ]) {
			let swept = dh.sweep(box({ synflood_burst: '16.5', syn_flood: on }))[0]?.errors ?? [];
			t.assert_deep_equal(map(swept, (e) => [ e.field, e.code, e.live ]), [ [ "synflood_burst", "invalid_format", on == '1' ] ], on);
		}
	});

	t.it('a limit that overflows in the kernel is an error, live while syn_flood is on', () => {
		for (let on in [ '1', '0' ])
			for (let opts in [ { synflood_rate: '1/minute', synflood_burst: '4294967295' }, { synflood_rate: '99999999999999999999999/h' } ]) {
				let swept = dh.sweep(box({ ...opts, syn_flood: on }))[0]?.errors ?? [];
				t.assert_deep_equal(map(swept, (e) => [ e.field, e.code, e.live ]), [ [ "synflood_rate", "out_of_range", on == '1' ] ], opts);
			}
		let r = dh.patch(box({}), ctx, { syn_flood: true, synflood_rate: '1/minute', synflood_burst: 4294967295 });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(codes(r, 'synflood_rate'), [ 'out_of_range' ]);
		t.assert_deep_equal(codes(dh.patch(box({ synflood_rate: '1/day', synflood_burst: '250000' }), ctx, { input: 'DROP' }), 'synflood_rate'),
		                    [ 'out_of_range' ]);
	});

	t.it('a bool reads null, and an unset one reads false', () => {
		let response = json(require('fs').readfile("build/openapi.json")).components.schemas.FirewallDefaultsResponse.properties;
		for (let opts in slice(REFUSED, 2)) {
			let opt = keys(opts)[0];
			t.assert_equal(dh.get(box(opts), ctx).body[opt], null, opt);
			t.assert_true(index(response[opt].type, "null") >= 0, opt);
			t.assert_equal(dh.get(box({}), ctx).body[opt], false, opt);
		}
	});

	t.it('a write of false over a refused bool fixes the section', () => {
		let c = box({ drop_invalid: 'YES' });
		t.assert_equal(dh.patch(c, ctx, { drop_invalid: false }).status, 200);
		t.assert_equal(c._state.uci.firewall.d.drop_invalid, '0');
		t.assert_deep_equal(dh.sweep(c), []);
	});

	t.it('a write that names the option replaces the stored value, and a null removes it', () => {
		let c = box({ synflood_rate: 'abc', synflood_burst: 'abc', drop_invalid: 'YES', syn_flood: 'maybe', tcp_syncookies: [ '1' ] });
		t.assert_equal(dh.patch(c, ctx, { synflood_rate: 30, synflood_burst: null,
		                                  drop_invalid: false, syn_flood: null, tcp_syncookies: null }).status, 200);
		t.assert_deep_equal(c._state.uci.firewall.d, { '.type': 'defaults', '.anonymous': true, input: 'ACCEPT',
		                                               synflood_rate: '30', drop_invalid: '0' });
		t.assert_equal(dh.get(c, ctx).body.synflood_rate, '30/second');
	});

	t.it('a value that fw4 takes is no error', () => {
		t.assert_deep_equal(dh.sweep(box({ synflood_burst: '0x10', synflood_rate: '! 25/m', drop_invalid: 'on' })), []);
	});

	// The stock /etc/config/firewall sets none of these bools, and fw4 reads an absent
	// tcp_syncookies as 1, so a write of the read must not pin them to the 0 that the read gives.
	t.it('a write of the read of a stock section writes nothing', () => {
		let c = box({ syn_flood: '1', output: 'ACCEPT', forward: 'REJECT', input: 'REJECT' });
		let before = sprintf("%J", c._state.uci.firewall.d);
		let body = dh.get(c, ctx).body;
		delete body.runtime;
		t.assert_equal(dh.patch(c, ctx, body).status, 200);
		t.assert_equal(sprintf("%J", c._state.uci.firewall.d), before);
		t.assert_deep_equal(filter(c._state.uci_ops, (op) => index([ "set", "delete", "delete-option" ], op[0]) >= 0), []);
		t.assert_equal(dh.patch(c, ctx, { tcp_syncookies: false }).status, 200);
		t.assert_equal(c._state.uci.firewall.d.tcp_syncookies, null);
	});
});

// LuCI's zones form writes synflood_protect, and fw4.uc of 25.12.5 reads it before syn_flood.
t.describe('firewall.defaults syn_flood says what fw4 applies', () => {
	let dh = handler.make_singleton(fw_defaults, { tx: { acquire: () => ({}), release: () => null,
	                                                     reload: () => null, check_services: () => null } });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let box = (opts) => ubus.stub({ uci: { firewall: {
		d: { '.type': 'defaults', '.anonymous': true, input: 'ACCEPT', ...opts },
	} } });
	let stored = (c) => [ c._state.uci.firewall.d.synflood_protect, c._state.uci.firewall.d.syn_flood ];
	let writes = (c) => filter(c._state.uci_ops, (op) => index([ "set", "delete", "delete-option" ], op[0]) >= 0);
	let codes = (r) => map(filter(r.body.errors ?? [], (e) => e.field == "syn_flood"), (e) => e.code);

	t.it('reads synflood_protect, and syn_flood only without it', () => {
		t.assert_equal(dh.get(box({ synflood_protect: '1' }), ctx).body.syn_flood, true);
		t.assert_equal(dh.get(box({ synflood_protect: 'off', syn_flood: '1' }), ctx).body.syn_flood, false);
		t.assert_equal(dh.get(box({ syn_flood: 'yes' }), ctx).body.syn_flood, true);
	});

	t.it('reads null when fw4 refuses either option', () => {
		for (let opts in [ { synflood_protect: 'maybe', syn_flood: '1' }, { synflood_protect: '1', syn_flood: 'maybe' },
		                   { synflood_protect: [ '1' ] } ])
			t.assert_equal(dh.get(box(opts), ctx).body.syn_flood, null, opts);
	});

	t.it('a write leaves fw4 applying the value, and true writes what LuCI writes', () => {
		let c = box({ synflood_protect: '1' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: false }).body.syn_flood, false);
		t.assert_deep_equal(stored(c), [ null, '0' ]);
		t.assert_equal(dh.patch(c, ctx, { syn_flood: true }).body.syn_flood, true);
		t.assert_deep_equal(stored(c), [ '1', null ]);
		c = box({ synflood_protect: '1', syn_flood: '1' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: false }).status, 200);
		t.assert_deep_equal(stored(c), [ null, '0' ]);
		c = box({ synflood_protect: 'on', syn_flood: '1' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: null }).body.syn_flood, false);
		t.assert_deep_equal(stored(c), [ null, null ]);
	});

	// 3.x wrote syn_flood '0' for false, and the stock section holds syn_flood '1'.
	t.it('a write that keeps the value writes nothing', () => {
		for (let opts in [ { synflood_protect: '1' }, { syn_flood: '0' }, { syn_flood: '1' }, { synflood_protect: '0', syn_flood: '1' } ]) {
			let c = box(opts);
			let read = dh.get(c, ctx).body.syn_flood;
			t.assert_equal(dh.patch(c, ctx, { syn_flood: read, input: 'DROP' }).status, 200, opts);
			t.assert_deep_equal(writes(c), [ [ "set", "firewall", "d", "input", "DROP" ] ], opts);
		}
	});

	t.it('a stored synflood_protect that fw4 refuses is an error of syn_flood', () => {
		let swept = dh.sweep(box({ synflood_protect: 'maybe', syn_flood: '1' }))[0]?.errors ?? [];
		t.assert_deep_equal(map(swept, (e) => [ e.field, e.code, e.live ]), [ [ "syn_flood", "invalid_format", true ] ]);
		t.assert_deep_equal(codes(dh.patch(box({ synflood_protect: [ '1' ] }), ctx, { input: 'DROP' })), [ "invalid_format" ]);
		let c = box({ synflood_protect: 'maybe' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: true }).status, 200);
		t.assert_deep_equal(stored(c), [ '1', null ]);
		c = box({ synflood_protect: 'maybe', syn_flood: 'maybe' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: null }).status, 200);
		t.assert_deep_equal(stored(c), [ null, null ]);
	});

	t.it('a write of either value over a refused option replaces both', () => {
		let c = box({ synflood_protect: 'maybe' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: false }).status, 200);
		t.assert_deep_equal(stored(c), [ null, '0' ]);
		c = box({ synflood_protect: '1', syn_flood: 'maybe' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: true }).status, 200);
		t.assert_deep_equal(stored(c), [ '1', null ]);
		c = box({ synflood_protect: '1', syn_flood: 'maybe' });
		t.assert_equal(dh.patch(c, ctx, { syn_flood: false }).status, 200);
		t.assert_deep_equal(stored(c), [ null, '0' ]);
	});

	t.it('a limit that nft refuses is live while fw4 applies syn_flood', () => {
		let limit = { synflood_rate: '1/minute', synflood_burst: '4294967295' };
		for (let opts in [ [ { synflood_protect: '1' }, true ], [ { synflood_protect: '0', syn_flood: '1' }, false ] ]) {
			let swept = dh.sweep(box({ ...limit, ...opts[0] }))[0]?.errors ?? [];
			t.assert_deep_equal(map(swept, (e) => [ e.field, e.live ]), [ [ "synflood_rate", opts[1] ] ], opts[0]);
		}
	});
});

// fw4.uc of 25.12.5 skips a zone, forwarding, rule, redirect or nat section when parse_opt refuses
// one of its bools.
t.describe('firewall section bools that fw4 refuses', () => {
	let ctx = { request_id: "01hx0000000000000000000000" };
	let response = json(require('fs').readfile("build/openapi.json")).components.schemas;
	// [ module, schema, section, field, unset read, a PATCH of another field ]
	const CASES = [
		[ 'zones', 'FirewallZones', { '.type': 'zone', name: 'guest' }, 'masq', false, { family: 'ipv4' } ],
		[ 'zones', 'FirewallZones', { '.type': 'zone', name: 'guest' }, 'mtu_fix', false, { family: 'ipv4' } ],
		[ 'zones', 'FirewallZones', { '.type': 'zone', name: 'guest' }, 'masq6', false, { family: 'ipv4' } ],
		[ 'zones', 'FirewallZones', { '.type': 'zone', name: 'guest' }, 'masq_allow_invalid', false, { family: 'ipv4' } ],
		[ 'ipsets', 'FirewallIpsets', { '.type': 'ipset', name: 'blocked', match: [ 'ip' ] }, 'enabled', true, { comment: 'x' } ],
		[ 'ipsets', 'FirewallIpsets', { '.type': 'ipset', name: 'blocked', match: [ 'ip' ] }, 'counters', false, { comment: 'x' } ],
		[ 'forwardings', 'FirewallForwardings', { '.type': 'forwarding', src: 'lan', dest: 'lan' }, 'enabled', true, { family: 'ipv4' } ],
		[ 'rules', 'FirewallRules', { '.type': 'rule', target: 'ACCEPT' }, 'enabled', true, { name: 'x' } ],
		[ 'nat', 'FirewallNat', { '.type': 'nat', target: 'MASQUERADE' }, 'enabled', true, { name: 'x' } ],
		[ 'redirects', 'FirewallRedirects', { '.type': 'redirect', src: 'lan' }, 'enabled', true, { name: 'x' } ],
		[ 'redirects', 'FirewallRedirects', { '.type': 'redirect', src: 'lan' }, 'reflection', null, { name: 'x' } ],
	];
	let each = (fn) => {
		for (let c in CASES) {
			let h = handler.make(loadfile(sprintf('src/resources/firewall.%s.uc', c[0]))(),
			                     { tx: { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null } });
			let box = (v) => {
				let s = { ...c[2], '.anonymous': false };
				if (v != null) s[c[3]] = v;
				return ubus.stub({ uci: { firewall: { z: { '.type': 'zone', '.anonymous': false, name: 'lan' }, s } } });
			};
			fn(h, box, c[3], c[4], c[5], sprintf('%s.%s', c[0], c[3]), c[1]);
		}
	};
	let swept = (h, c) => map(filter(h.sweep(c), (f) => f.id == 's')[0]?.errors ?? [], (e) => [ e.field, e.code, e.live ]);
	let stored = (c, opt) => c._state.uci.firewall.s[opt];

	t.it('a refused value reads null and is a live error of the section', () => {
		each((h, box, opt, unset, other, label, schema) => {
			t.assert_true(index(response[schema + 'Response'].properties[opt].type, "null") >= 0, label);
			for (let v in [ 'YES', 'enabled', '2', [ '1' ] ]) {
				t.assert_equal(h.get_one(box(v), ctx, 's').body[opt], null, label);
				t.assert_deep_equal(swept(h, box(v)), [ [ opt, "invalid_format", true ] ], label);
			}
		});
	});

	t.it('blocks a PATCH of another field', () => {
		each((h, box, opt, unset, other, label) => {
			let c = box('YES');
			let r = h.patch(c, ctx, 's', other);
			t.assert_equal(r.status, 422, label);
			t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ opt, "invalid_format" ] ], label);
			t.assert_equal(stored(c, opt), 'YES', label);
		});
	});

	t.it('a PATCH that sends the field replaces the value, and a null removes it', () => {
		each((h, box, opt, unset, other, label) => {
			for (let v in [ true, false ]) {
				let c = box('YES');
				let r = h.patch(c, ctx, 's', { ...other, [opt]: v });
				t.assert_equal(r.status, 200, label);
				t.assert_equal(r.body[opt], v, label);
				t.assert_equal(stored(c, opt), v ? '1' : '0', label);
				t.assert_deep_equal(swept(h, c), [], label);
			}
			let c = box([ '1' ]);
			t.assert_equal(h.patch(c, ctx, 's', { [opt]: null }).status, 200, label);
			t.assert_equal(stored(c, opt), null, label);
			t.assert_equal(h.get_one(c, ctx, 's').body[opt], unset, label);
		});
	});

	t.it('a PUT that leaves the field out removes the value', () => {
		each((h, box, opt, unset, other, label) => {
			let c = box('YES');
			let read = h.get_one(c, ctx, 's').body;
			delete read.runtime;
			delete read[opt];
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, label);
			t.assert_equal(stored(c, opt), null, label);
		});
	});

	t.it('an unset value reads its default, and a value that fw4 takes reads as before', () => {
		each((h, box, opt, unset, other, label) => {
			t.assert_equal(h.get_one(box(null), ctx, 's').body[opt], unset, label);
			for (let v in [ 'on', 'yes', 'no', 'false' ]) {
				let c = box(v);
				t.assert_equal(h.get_one(c, ctx, 's').body[opt], v == 'on' || v == 'yes', label);
				t.assert_deep_equal(swept(h, c), [], label);
				t.assert_equal(h.patch(c, ctx, 's', other).status, 200, label);
				t.assert_equal(stored(c, opt), v, label);
			}
		});
	});
});

t.describe('firewall.zones masq_src and masq_dest', () => {
	let ctx = { request_id: "01hx0000000000000000000000" };
	let zh = handler.make(zones, { tx: { acquire: () => ({}), release: () => null,
	                                     reload: () => null, check_services: () => null } });
	let box = (s, ubus_responses) => ubus.stub({
		uci: { network: { lan: { '.type': 'interface', '.anonymous': false, proto: 'static' },
		                  on: { '.type': 'interface', '.anonymous': false, disabled: '0' },
		                  off: { '.type': 'interface', '.anonymous': false, disabled: '1' },
		                  gone: { '.type': 'interface', '.anonymous': false, disabled: 'true' } },
		       firewall: { z: { '.type': 'zone', '.anonymous': false, name: 'wan', masq: '1', ...s } } },
		ubus: ubus_responses ?? { "network.interface dump": { interface: [ { interface: 'wan_6' }, { interface: 'gone' } ] } } });
	let stored = (c) => c._state.uci.firewall.z;

	t.it('reads an option and a list, and writes, clears and drops them', () => {
		for (let f in [ 'masq_src', 'masq_dest' ]) {
			let c = box({ [f]: '10.0.0.0/8 !lan' });
			let read = zh.get_one(c, ctx, 'z').body;
			t.assert_deep_equal(read[f], [ '10.0.0.0/8', '!lan' ]);
			delete read.runtime;
			t.assert_equal(zh.replace(c, ctx, 'z', { ...read, [f]: [ '!10.1.0.0/16', 'fd00::/8' ] }).status, 200);
			t.assert_deep_equal(stored(c)[f], [ '!10.1.0.0/16', 'fd00::/8' ]);
			t.assert_equal(zh.patch(c, ctx, 'z', { [f]: null }).status, 200);
			t.assert_equal(stored(c)[f], null);
			c = box({ [f]: [ 'lan' ] });
			t.assert_equal(zh.replace(c, ctx, 'z', { name: 'wan' }).status, 200);
			t.assert_equal(stored(c)[f], null);
			t.assert_equal(zh.get_one(c, ctx, 'z').body[f], null);
		}
	});

	t.it('refuses an entry for which fw4 skips the zone, stored or sent', () => {
		for (let f in [ 'masq_src', 'masq_dest' ]) {
			for (let v in [ '', '!', '10.0.0.0/33', 'router.example.com', '10.0.0.9-10.0.0.1' ]) {
				let r = zh.patch(box({}), ctx, 'z', { [f]: [ 'lan', v ] });
				t.assert_equal(r.status, 422, v);
				t.assert_equal(r.body.errors[0].field, f + "[1]", v);
			}
			t.assert_equal(zh.patch(box({ [f]: [ '10.0.0.0/33' ] }), ctx, 'z', { mtu_fix: true }).status, 422);
		}
	});

	t.it('refuses a name that neither the network config nor netifd has, and a disabled interface', () => {
		let status = (v, u) => zh.patch(box({}, u), ctx, 'z', { masq_src: [ v ] }).status;
		for (let v in [ 'lan', '! lan', 'on', 'wan_6', '!wan_6' ]) t.assert_equal(status(v), 200, v);
		for (let v in [ 'lna', '!lna', 'off', '!off', 'gone' ]) t.assert_equal(status(v), 422, v);
		t.assert_equal(status('lna', {}), 200);
		t.assert_equal(status('lna', { "network.interface dump": { _error: "no netifd" } }), 200);
	});
});

t.describe('firewall.redirects', () => {
	t.it('contract', () => {
		t.assert_equal(redirects.package, "firewall");
		t.assert_equal(redirects.type, "redirect");
	});

	t.it('fromUci defaults target to DNAT', () => {
		let r = redirects.fromUci({ '.name': 'fwd1', '.anonymous': false, '.type': 'redirect',
		                            src: 'wan' });
		t.assert_equal(r.target, 'DNAT');
		t.assert_equal(r.match.src_zone, 'wan');
	});

	t.it('validate rejects missing src_zone', () => {
		let errs = redirects.validate({ target: 'DNAT', match: {} }, null);
		let sz = filter(errs, function(e) { return e.field == "match.src_zone"; });
		t.assert_equal(sz[0].code, 'required');
	});

	t.it('validate rejects bad dest_ip', () => {
		let errs = redirects.validate({ target: 'DNAT',
		                                match: { src_zone: 'wan', dest_ip: '999.0.0.1' } }, null);
		let de = filter(errs, function(e) { return match(e.field, /^match\.dest_ip/); });
		t.assert_equal(de[0].code, 'invalid_format');
	});

	t.it('validate accepts port ranges given as scalars', () => {
		let errs = redirects.validate({ target: 'DNAT',
		                                match: { src_zone: 'wan', src_dport: '8000-8100' } }, null);
		t.assert_equal(length(errs), 0);
	});

	// fw4 marks src_dport a scalar on a redirect, so a second value would be
	// written as a uci list and make it discard the whole section.
	// Two values used to be a 422 at apply from a hand-written rule. The scalar type says the
	// same thing earlier and in a form a generated client can see, so the check moved from
	// validate() to the central type gate.
	t.it('a second value on a scalar match option is a type error, not a late conflict', () => {
		let handler = require('handler');
		let errs = handler.check_schema_types(redirects.schema_properties,
		                                      { match: { src_dport: ['8000-8100', '9000'] } });
		let e = filter(errs, function(x) { return x.field == "match.src_dport"; });
		t.assert_equal(e[0].code, "invalid_type");
	});

	t.it('validate accepts a single port range', () => {
		let errs = redirects.validate({ target: 'DNAT',
		                                match: { src_zone: 'wan', src_dport: '8000-8100' } }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('fromUci surfaces the scalar match options as scalars', () => {
		let r = redirects.fromUci({ '.name': 'fwd1', '.anonymous': false, '.type': 'redirect',
		                            src: 'wan', src_dport: '8443', dest_port: '443', dest_ip: '192.168.1.10' });
		t.assert_equal(r.match.src_dport, '8443');
		t.assert_equal(r.match.dest_port, '443');
		t.assert_equal(r.match.dest_ip, '192.168.1.10');
		t.assert_equal(r.match.src_ip, null);
	});

	// A hand-written `list dest_ip` is a section fw4 discards whole, and there is no field
	// here to say so. The first value is what the declared type can carry; the old array
	// shape promised at most one anyway, so nothing that used to be reported is lost.
	t.it('reports the first value when uci holds a list fw4 would reject', () => {
		let r = redirects.fromUci({ '.name': 'fwd2', '.anonymous': false, '.type': 'redirect',
		                            src: 'wan', dest_ip: ['192.168.1.10', '192.168.1.11'] });
		t.assert_equal(r.match.dest_ip, '192.168.1.10');
	});
});

t.describe('network.interfaces', () => {
	t.it('contract', () => {
		t.assert_equal(interfaces.package, "network");
		t.assert_equal(interfaces.type, "interface");
		t.assert_deep_equal(interfaces.reload, ["network"]);
	});

	t.it('fromUci surfaces proto and addresses', () => {
		let r = interfaces.fromUci({ '.name': 'lan', '.anonymous': false, '.type': 'interface',
		                             proto: 'static', ipaddr: '192.168.1.1', netmask: '255.255.255.0' });
		t.assert_equal(r.proto, 'static');
		t.assert_equal(r.ipaddr, '192.168.1.1');
		t.assert_equal(r.netmask, '255.255.255.0');
	});

	t.it('validate requires ipaddrs for static proto', () => {
		let errs = interfaces.validate({ proto: 'static' }, null);
		let ip = filter(errs, function(e) { return e.field == "ipaddrs"; });
		t.assert_equal(ip[0].code, 'required');
	});

	// `ipaddr` is read-only from 3.0.0 and nothing writes it, so a body carrying it alone
	// must not satisfy the requirement: doing so created an addressless static interface
	// and answered 200. Relaxing the rule to accept IPv6 must not reopen that.
	t.it('validate does not accept the read-only ipaddr in place of ipaddrs', () => {
		let errs = interfaces.validate({ proto: 'static', ipaddr: '192.0.2.99' }, null);
		let ip = filter(errs, function(e) { return e.field == "ipaddrs" && e.code == "required"; });
		t.assert_equal(length(ip), 1);
	});

	// LuCI's static form marks neither address family required, so an interface addressed
	// only over IPv6 is valid there and has to be here.
	t.it('validate accepts a static interface addressed only over IPv6', () => {
		t.assert_equal(length(interfaces.validate(
			{ proto: 'static', ip6addrs: ['fd00:db8::1/64'] }, null)), 0);
	});

	t.it('validate accepts both families together', () => {
		t.assert_equal(length(interfaces.validate(
			{ proto: 'static', ipaddrs: ['192.0.2.1/24'], ip6addrs: ['fd00:db8::1/64'] }, null)), 0);
	});

	t.it('validate rejects an ip6addrs entry that is not an IPv6 address', () => {
		let errs = interfaces.validate({ proto: 'static', ip6addrs: ['192.0.2.1'] }, null);
		let e6 = filter(errs, function(e) { return e.field == "ip6addrs[0]"; });
		t.assert_equal(e6[0].code, 'invalid_format');
	});

	t.it('fromUci surfaces list ip6addr as ip6addrs, and null when absent', () => {
		let v6 = interfaces.fromUci({ '.name': 'v6', '.anonymous': false, '.type': 'interface',
		                              proto: 'static', ip6addr: ['fd00::1/64', 'fd00::2/64'] });
		t.assert_deep_equal(v6.ip6addrs, ['fd00::1/64', 'fd00::2/64']);
		let v4 = interfaces.fromUci({ '.name': 'v4', '.anonymous': false, '.type': 'interface',
		                              proto: 'static', ipaddr: '192.0.2.1' });
		t.assert_equal(v4.ip6addrs, null);
	});

	// The three fields LuCI offers on a static interface that had no counterpart here. Each
	// has a distinct accepted shape, which is the only reason they are worth separate cases.
	t.it('accepts the static IPv6 and broadcast fields LuCI declares', () => {
		t.assert_equal(length(interfaces.validate(
			{ proto: 'static', ipaddrs: ['192.0.2.1/24'], broadcast: '192.0.2.255',
			  ip6addrs: ['fd00::1/64'], ip6gw: 'fd00::ffff', ip6prefix: ['fd00:beef::/48'] }, null)), 0);
	});

	t.it('rejects a broadcast that is not IPv4, and a prefixed ip6gw', () => {
		let b = filter(interfaces.validate({ proto: 'static', ipaddrs: ['192.0.2.1/24'],
		                                     broadcast: 'fd00::1' }, null),
		               function(e) { return e.field == 'broadcast'; });
		t.assert_equal(b[0].code, 'invalid_format');
		// netifd wants the gateway bare; a prefix length here is the common mistake.
		let g = filter(interfaces.validate({ proto: 'static', ipaddrs: ['192.0.2.1/24'],
		                                     ip6gw: 'fd00::ffff/64' }, null),
		               function(e) { return e.field == 'ip6gw'; });
		t.assert_equal(g[0].code, 'invalid_format');
	});

	// Static address fields on a dhcp body once reached uci, where toUci wrote them and
	// `999.999.999.999` landed on a real box. They are refused as not applying, once each.
	t.it('refuses static address fields on another proto, once each', () => {
		let errs = interfaces.validate({ proto: 'dhcp', broadcast: '999.999.999.999',
		                                 ip6gw: 'not-an-address', gateway: 'nope' }, null);
		for (let f in ['broadcast', 'ip6gw', 'gateway']) {
			let e = filter(errs, function(x) { return x.field == f; });
			t.assert_equal(length(e), 1);
			t.assert_equal(e[0].code, 'conflict');
		}
	});

	t.it('still asks for an address only when the proto is static', () => {
		let dhcp = filter(interfaces.validate({ proto: 'dhcp' }, null),
		                  function(e) { return e.code == 'required'; });
		t.assert_equal(length(dhcp), 0);
		let stat = filter(interfaces.validate({ proto: 'static' }, null),
		                  function(e) { return e.field == 'ipaddrs' && e.code == 'required'; });
		t.assert_equal(length(stat), 1);
	});

	t.it('accepts ip6prefix with or without a prefix length', () => {
		for (let v in ['fd00:beef::/48', 'fd00:beef::1'])
			t.assert_equal(length(interfaces.validate(
				{ proto: 'static', ipaddrs: ['192.0.2.1/24'], ip6prefix: v }, null)), 0);
	});

	t.it('toUci writes ip6addrs onto the uci ip6addr option', () => {
		let u = interfaces.toUci({ proto: 'static', ip6addrs: ['fd00::1/64'] });
		t.assert_deep_equal(u.ip6addr, ['fd00::1/64']);
	});

	t.it('validate accepts dhcp without an address', () => {
		let errs = interfaces.validate({ proto: 'dhcp' }, null);
		t.assert_equal(length(errs), 0);
	});

	// v2.0.2 C1: caller-supplied `name` for wireguard interfaces.
	const WG = "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=";  // example key

	// 2.2.0: `name` is deprecated in favour of `id`. Both accepted during
	// the deprecation window; must match if both supplied.
	t.it('validate accepts id alone (the 2.2.0 canonical input)', () => {
		let errs = interfaces.validate({ proto: 'wireguard', id: 'wg_prod',
			private_key: WG, addresses: ['10.0.0.1/24'] }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('validate accepts matching id and name', () => {
		let errs = interfaces.validate({ proto: 'static', id: 'lan', name: 'lan',
			ipaddr: '192.168.1.1' }, null);
		let ne = filter(errs, function(e) { return e.field == "name" || e.field == "id"; });
		t.assert_equal(length(ne), 0);
	});

	t.it('validate rejects id that exceeds IFNAMSIZ for proto=wireguard', () => {
		let errs = interfaces.validate({ proto: 'wireguard',
			id: 'this_is_way_too_long_for_ifnamsiz',
			private_key: WG, addresses: ['10.0.0.1/24'] }, null);
		let ie = filter(errs, function(e) { return e.field == "id" && e.code == "invalid_format"; });
		t.assert_equal(length(ie), 1);
	});

	t.it('id_for_create falls back to a `wg_<11-char>` id when no id is given and proto=wireguard', () => {
		let id = interfaces.id_for_create({ proto: 'wireguard' });
		t.assert_equal(length(id), 14);
		t.assert_match(id, /^wg_[0-9a-hjkmnp-tv-z]{11}$/);
	});

	t.it('id_for_create returns null for non-wireguard protos when no name is supplied', () => {
		t.assert_equal(interfaces.id_for_create({ proto: 'static' }), null);
		t.assert_equal(interfaces.id_for_create({ proto: 'dhcp' }), null);
		t.assert_equal(interfaces.id_for_create({}), null);
		t.assert_equal(interfaces.id_for_create(null), null);
	});

	// (Framework owns the in-package section-existence check as of 2.2.0;
	// the per-resource tests for that behavior moved into the handler-level
	// create tests.)

	t.it('validate rejects unknown proto', () => {
		let errs = full_validate(interfaces, { proto: 'whatever' }, null);
		let pe = filter(errs, function(e) { return e.field == "proto"; });
		t.assert_equal(pe[0].code, 'not_in_enum');
	});

	t.it('validate rejects octets > 255 in an ipaddrs CIDR', () => {
		let errs = interfaces.validate({ proto: 'static', ipaddrs: ['999.0.0.1/24'] }, null);
		let ip = filter(errs, function(e) { return e.field == "ipaddrs[0]"; });
		t.assert_equal(ip[0].code, 'invalid_format');
	});

	t.it('validate rejects prefix > 32 in an ipaddrs CIDR', () => {
		let errs = interfaces.validate({ proto: 'static', ipaddrs: ['192.168.1.0/99'] }, null);
		let ip = filter(errs, function(e) { return e.field == "ipaddrs[0]"; });
		t.assert_equal(ip[0].code, 'invalid_format');
	});

	t.it('validate rejects octets > 255 in netmask', () => {
		let errs = interfaces.validate({ proto: 'static', ipaddr: '192.168.1.1', netmask: '999.0.0.0' }, null);
		let nm = filter(errs, function(e) { return e.field == "netmask"; });
		t.assert_equal(nm[0].code, 'invalid_format');
	});

	t.it('proto=wireguard requires private_key + addresses', () => {
		let errs = interfaces.validate({ proto: 'wireguard' }, null);
		let pk = filter(errs, function(e) { return e.field == "private_key"; });
		let ad = filter(errs, function(e) { return e.field == "addresses"; });
		t.assert_equal(pk[0].code, 'required');
		t.assert_equal(ad[0].code, 'required');
	});

	t.it('proto=wireguard rejects bad private_key shape', () => {
		let errs = interfaces.validate({
			proto: 'wireguard', private_key: 'tooshort',
			addresses: ['10.42.0.1/16'],
		}, null);
		let pk = filter(errs, function(e) { return e.field == "private_key"; });
		t.assert_equal(pk[0].code, 'invalid_format');
	});

	t.it('proto=wireguard accepts a real-shape key + CIDRs', () => {
		let errs = interfaces.validate({
			proto: 'wireguard',
			private_key: 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=',
			addresses: ['10.42.0.1/16'],
			listen_port: 51820,
		}, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('fromUci on wireguard surfaces has_private_key but masks the key', () => {
		let r = interfaces.fromUci({
			'.name': 'wg1', '.anonymous': false, '.type': 'interface',
			proto: 'wireguard', listen_port: '51820',
			private_key: 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=',
			addresses: ['10.42.0.1/16'],
		});
		t.assert_true(r.has_private_key);
		t.assert_equal(r.private_key, null);
		t.assert_deep_equal(r.addresses, ['10.42.0.1/16']);
	});

	// A wireguard interface could not be written through PUT at all before the
	// handler learned to restore a masked secret: the read view hides
	// private_key and validate requires it, so the round-trip 422'd.
	t.it('PUT and PATCH both keep a private_key the read view hid', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let seed = function() {
			return ubus.stub({ uci: { network: {
				wg1: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
				       private_key: 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=',
				       addresses: ['10.42.0.1/16'], listen_port: '51820' },
			} } });
		};

		let c1 = seed();
		t.assert_equal(ifh.patch(c1, ctx, 'wg1', { listen_port: 51999 }).status, 200);
		t.assert_equal(c1._state.uci.network.wg1.private_key,
			'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=');

		let c2 = seed();
		t.assert_equal(ifh.replace(c2, ctx, 'wg1',
			{ proto: 'wireguard', addresses: ['10.42.0.1/16'], listen_port: 51999 }).status, 200);
		t.assert_equal(c2._state.uci.network.wg1.private_key,
			'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=');
	});

	// The read masks private_key, so a PATCH did not count it among the options of the old proto,
	// and a switch away from wireguard kept it, where a PUT and LuCI's protocol switch remove it.
	t.it('a PATCH of either kind that switches away from wireguard removes private_key, as a PUT does, and one that does not switch keeps a hidden key', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let seed = () => ubus.stub({ uci: { network: {
			wg1: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
			       private_key: 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=',
			       addresses: ['10.42.0.1/16'], listen_port: '51820', mtu: '1420' },
		} } });
		let to_static = { proto: 'static', ipaddrs: ['10.42.0.1/16'] };
		let jp = [ { op: 'replace', path: '/proto', value: 'static' }, { op: 'add', path: '/ipaddrs', value: to_static.ipaddrs } ];
		for (let w in [ [ ctx, to_static, 'patch' ], [ { ...ctx, json_patch: true }, jp, 'patch' ], [ ctx, to_static, 'replace' ] ]) {
			let c = seed();
			let r = ifh[w[2]](c, w[0], 'wg1', w[1]);
			t.assert_equal(r.status, 200, r.body);
			let s = c._state.uci.network.wg1;
			t.assert_deep_equal([ s.proto, s.private_key, s.listen_port, s.addresses ], [ 'static', null, null, null ], w);
		}
		let c = seed();
		t.assert_equal(ifh.patch(c, ctx, 'wg1', to_static).status, 200);
		t.assert_equal(c._state.uci.network.wg1.mtu, '1420');
		c._state.uci.network.wg1.private_key = 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=';
		t.assert_equal(ifh.patch(c, ctx, 'wg1', { mtu: 1400 }).status, 200);
		t.assert_equal(c._state.uci.network.wg1.private_key, 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=');
	});

	// wg refuses a key whose 2 unused bits are not zero. A PUT carries the stored key forward, so
	// it is refused for a stored one until it sends a new key.
	t.it('refuses a private_key that wg refuses, also a stored one that a PUT carries', () => {
		const BAD = 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVB=';
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { network: {
			wg1: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
			       private_key: BAD, addresses: ['10.42.0.1/16'] },
		} } });
		let body = { proto: 'wireguard', addresses: ['10.42.0.1/16'], listen_port: 51999 };
		let r = ifh.replace(c, ctx, 'wg1', body);
		t.assert_equal(r.status, 422);
		let pk = filter(r.body.errors, (e) => e.field == 'private_key');
		t.assert_true(length(pk) == 1 && index(pk[0].message, 'send a new one') >= 0, pk);
		t.assert_equal(ifh.replace(c, ctx, 'wg1', { ...body, private_key: BAD }).status, 422);
		t.assert_equal(ifh.replace(c, ctx, 'wg1',
			{ ...body, private_key: 'kK1+oLkW2yqs82bEN6FzVuOmIesYjY9hbAJTSAJfBVA=' }).status, 200);
	});

	t.it('toUci stringifies numeric ip6assign', () => {
		let u = interfaces.toUci({ proto: 'dhcp', ip6assign: 64 });
		t.assert_equal(u.ip6assign, '64');
	});
});

let uhttpd_inst = loadfile('src/resources/uhttpd.instances.uc')();

t.describe('uhttpd.instances self-lockout protection', () => {
	t.it("validate(id='main') rejects a body that omits uapi's ucode_prefix, even with the 3.x mount", () => {
		let errs = uhttpd_inst.validate({
			listen_http: ['0.0.0.0:80'],
			listen_https: ['0.0.0.0:443'],
			ucode_prefix: ['/api/v3=/usr/share/uapi/main.uc', '/foo=/etc/foo.uc'],
		}, null, 'main');
		let found = false;
		for (let e in errs)
			if (e.field == 'ucode_prefix' && e.code == 'conflict') { found = true; break; }
		t.assert_true(found);
	});

	t.it("validate(id='main') accepts a body that keeps uapi's ucode_prefix", () => {
		let errs = uhttpd_inst.validate({
			listen_http: ['0.0.0.0:80'],
			ucode_prefix: ['/api/v4=/usr/share/uapi/main.uc', '/foo=/etc/foo.uc'],
		}, null, 'main');
		for (let e in errs)
			t.assert_not_equal(e.field + ':' + e.code, 'ucode_prefix:conflict');
	});

	t.it("validate(id='other') does NOT enforce the lockout check", () => {
		let errs = uhttpd_inst.validate({
			listen_http: ['0.0.0.0:81'],
			ucode_prefix: ['/foo=/etc/foo.uc'],
		}, null, 'other');
		for (let e in errs)
			t.assert_not_equal(e.field + ':' + e.code, 'ucode_prefix:conflict');
	});

	t.it("validate rejects bogus listen entries with invalid_format", () => {
		let errs = full_validate(uhttpd_inst, {
			listen_http: ['no-port-here'],
			ucode_prefix: ['/api/v4=/usr/share/uapi/main.uc'],
		}, null);
		let found = false;
		for (let e in errs)
			if (e.code == 'invalid_format') { found = true; break; }
		t.assert_true(found);
	});

	function with_instances() {
		return ubus.stub({ uci: { uhttpd: {
			main:  { '.type': 'uhttpd', '.anonymous': false, listen_http: ['0.0.0.0:80'],
			         ucode_prefix: ['/api/v4=/usr/share/uapi/main.uc'] },
			extra: { '.type': 'uhttpd', '.anonymous': false, listen_http: ['0.0.0.0:8081'],
			         ucode_prefix: ['/api/v4=/usr/share/uapi/main.uc'] },
		} } });
	}
	let uh = handler.make(uhttpd_inst, { tx: { acquire: () => ({}), release: () => null,
	                                           reload: () => null, check_services: () => null } });
	let uctx = { request_id: "01hx0000000000000000000000" };

	t.it("a DELETE of main while it holds uapi's entry answers 422 conflict on ucode_prefix and keeps the section", () => {
		let c = with_instances();
		let r = uh.remove(c, uctx, 'main');
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.code, 'validation_failed');
		t.assert_deep_equal(map(r.body.errors, (e) => e.field + ':' + e.code), [ 'ucode_prefix:conflict' ]);
		t.assert_deep_equal(c._state.uci.uhttpd.main.ucode_prefix, ['/api/v4=/usr/share/uapi/main.uc']);
	});

	t.it("a DELETE of another instance, or of a main without uapi's entry, still removes it", () => {
		let c = with_instances();
		t.assert_equal(uh.remove(c, uctx, 'extra').status, 204);
		t.assert_equal(c._state.uci.uhttpd.extra, null);
		c._state.uci.uhttpd.main.ucode_prefix = ['/api/v3=/usr/share/uapi/main.uc'];
		t.assert_equal(uh.remove(c, uctx, 'main').status, 204);
		t.assert_equal(c._state.uci.uhttpd.main, null);
	});

	t.it("the bare handler of /uapi/batch refuses the DELETE of main too", () => {
		let c = with_instances();
		let r = handler.make(uhttpd_inst, { tx: { bare: true } }).remove(c, uctx, 'main');
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(map(r.body.errors, (e) => e.field + ':' + e.code), [ 'ucode_prefix:conflict' ]);
		t.assert_true(c._state.uci.uhttpd.main != null);
	});
});

t.describe('network.interfaces proto=dhcp client fields', () => {
	t.it('fromUci surfaces peerdns/defaultroute/metric/hostname/clientid', () => {
		let r = interfaces.fromUci({
			'.name': 'wan', '.anonymous': false,
			proto: 'dhcp', device: 'eth1',
			peerdns: '0', defaultroute: '1', metric: '100',
			hostname: 'router', clientid: 'aa:bb',
		});
		t.assert_equal(r.proto, 'dhcp');
		t.assert_false(r.peerdns);
		t.assert_true(r.defaultroute);
		t.assert_equal(r.metric, 100);
		t.assert_equal(r.hostname, 'router');
		t.assert_equal(r.clientid, 'aa:bb');
	});
	t.it('toUci serializes the dhcp fields under proto=dhcp', () => {
		let u = interfaces.toUci({
			proto: 'dhcp', peerdns: false, defaultroute: true,
			metric: 50, hostname: 'r', clientid: 'x',
		});
		t.assert_equal(u.peerdns, '0');
		t.assert_equal(u.defaultroute, '1');
		t.assert_equal(u.metric, '50');
		t.assert_equal(u.hostname, 'r');
		t.assert_equal(u.clientid, 'x');
	});
	t.it('validate rejects negative metric on dhcp', () => {
		let errs = full_validate(interfaces, { proto: 'dhcp', device: 'eth1', metric: -3 }, null);
		let found = false;
		for (let e in errs)
			if (e.field == 'metric' && e.code == 'out_of_range') { found = true; break; }
		t.assert_true(found);
	});
});

// netifd registers protocol handlers by scanning /lib/netifd/proto at startup
// and caches the result: a reload does not rescan, only a restart does. So a
// protocol whose package is absent, or was installed after netifd started, is
// silently discarded and reported as "none" while uci keeps the requested
// value. uapi does not refuse the write, because the config is legitimate and
// only the runtime is behind; it surfaces netifd's view so the gap is visible.
t.describe('network.interfaces effective_proto', () => {
	function with_status(status) {
		let c = ubus.stub({ uci: { network: {} } });
		c.set_ubus_response("network.interface.wg0", "status", status);
		return c;
	}
	const SECTION = { '.name': 'wg0', '.anonymous': false, proto: 'wireguard' };

	t.it('surfaces what netifd is running, not what uci asked for', () => {
		let r = interfaces.fromUci(SECTION, with_status({ up: false, proto: 'none' }));
		t.assert_equal(r.proto, 'wireguard');
		t.assert_equal(r.runtime.effective_proto, 'none');
	});

	t.it('agrees with uci when the handler is registered', () => {
		let r = interfaces.fromUci(SECTION, with_status({ up: true, proto: 'wireguard' }));
		t.assert_equal(r.runtime.effective_proto, 'wireguard');
	});

	t.it('never makes a write fail', () => {
		let body = { proto: 'wwan' };
		t.assert_equal(length(filter(interfaces.validate(body, with_status({ proto: 'none' })),
		                             function(e) { return e.field == "proto"; })), 0);
	});

	t.it('is null when netifd cannot be asked at all', () => {
		t.assert_equal(interfaces.fromUci(SECTION, null).runtime.effective_proto, null);
		let r = interfaces.fromUci(SECTION, ubus.stub({ uci: { network: {} } }));
		t.assert_equal(r.runtime.effective_proto ?? null, null);
	});
});

// Deduplicated per code, as the handler merges schema and validate() errors for the response.
function field_codes(errs, field) {
	let codes = [];
	for (let e in errs)
		if (e.field == field && index(codes, e.code) == -1) push(codes, e.code);
	return codes;
}

t.describe('network.interfaces proto=dhcpv6 client fields', () => {
	t.it('fromUci surfaces reqprefix/reqaddress/delegate/peerdns', () => {
		let r = interfaces.fromUci({
			'.name': 'wan6', '.anonymous': false,
			proto: 'dhcpv6', device: 'eth1',
			reqprefix: 'auto', reqaddress: 'try',
			delegate: '0', peerdns: '0',
		});
		t.assert_equal(r.proto, 'dhcpv6');
		t.assert_equal(r.reqprefix, 'auto');
		t.assert_equal(r.reqaddress, 'try');
		t.assert_false(r.delegate);
		t.assert_false(r.peerdns);
	});
	t.it('toUci serializes dhcpv6 fields', () => {
		let u = interfaces.toUci({
			proto: 'dhcpv6', reqprefix: 56, reqaddress: 'force', delegate: true,
		});
		t.assert_equal(u.reqprefix, '56');
		t.assert_equal(u.reqaddress, 'force');
		t.assert_equal(u.delegate, '1');
	});
	t.it('validate rejects bad reqaddress enum', () => {
		let errs = full_validate(interfaces, { proto: 'dhcpv6', reqaddress: 'always' }, null);
		t.assert_deep_equal(field_codes(errs, 'reqaddress'), [ 'not_in_enum' ]);
	});
});

t.describe('network.interfaces ip6assign group, read and written for every proto', () => {
	t.it('fromUci reads the group on a static interface', () => {
		let r = interfaces.fromUci({
			'.name': 'lan', '.anonymous': false, proto: 'static', ipaddr: [ '192.168.1.1/24' ],
			ip6assign: '64', ip6hint: '5', ip6ifaceid: 'eui64',
			ip6class: [ 'local', 'wan6' ], ip6weight: '10',
		});
		t.assert_equal(r.ip6assign, 64);
		t.assert_equal(r.ip6hint, '5');
		t.assert_equal(r.ip6ifaceid, 'eui64');
		t.assert_deep_equal(r.ip6class, [ 'local', 'wan6' ]);
		t.assert_equal(r.ip6weight, 10);
	});
	t.it('fromUci reads the group as null when uci has none of it', () => {
		let r = interfaces.fromUci({ '.name': 'lan', '.anonymous': false, proto: 'static' });
		t.assert_equal(r.ip6hint, null);
		t.assert_equal(r.ip6ifaceid, null);
		t.assert_equal(r.ip6class, null);
		t.assert_equal(r.ip6weight, null);
	});
	t.it('fromUci splits a scalar ip6class on whitespace, as netifd does', () => {
		let r = interfaces.fromUci({ '.name': 'lan', '.anonymous': false, proto: 'static', ip6class: 'local  wan6' });
		t.assert_deep_equal(r.ip6class, [ 'local', 'wan6' ]);
	});
	t.it('toUci writes the group on a static interface, and an empty ip6class not at all', () => {
		let u = interfaces.toUci({
			proto: 'static', ipaddrs: [ '192.168.1.1/24' ],
			ip6assign: 64, ip6hint: '5', ip6ifaceid: '::5', ip6class: [ 'local' ], ip6weight: 10,
		});
		t.assert_equal(u.ip6hint, '5');
		t.assert_equal(u.ip6ifaceid, '::5');
		t.assert_deep_equal(u.ip6class, [ 'local' ]);
		t.assert_equal(u.ip6weight, '10');
		t.assert_equal(interfaces.toUci({ proto: 'static', ip6hint: '' }).ip6hint, '');
		t.assert_false(exists(interfaces.toUci({ proto: 'static', ip6class: [] }), 'ip6class'));
	});
	t.it('validate accepts the hint and interface id forms LuCI accepts', () => {
		for (let hint in [ '1', 'a', '0x1f', 'fffffffe', '000000001', '0', '' ])
			t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'static', ip6hint: hint }, null), 'ip6hint'), [], hint);
		for (let id in [ 'eui64', 'random', '::1', '::1:2', '0:0:0:0:1::', '' ])
			t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'static', ip6ifaceid: id }, null), 'ip6ifaceid'), [], id);
	});
	t.it('validate refuses a prefix, a non-hex value and a hint at or above 0xffffffff', () => {
		for (let hint in [ '2001:db8::/56', 'zz', 'ffffffff', '100000000', '0x' ])
			t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'static', ip6hint: hint }, null), 'ip6hint'), [ 'invalid_format' ], hint);
	});
	t.it('validate refuses an interface id with a network half, or no address at all', () => {
		for (let id in [ '2001:db8::1', 'foo', '1', '::1/64' ])
			t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'static', ip6ifaceid: id }, null), 'ip6ifaceid'), [ 'invalid_format' ], id);
	});
	t.it('refuses an ip6class entry no interface can be named, and a weight outside INT32', () => {
		let errs = full_validate(interfaces, { proto: 'static', ip6class: [ 'local', 'bad class' ], ip6weight: -1 }, null);
		t.assert_deep_equal(field_codes(errs, 'ip6class[0]'), []);
		t.assert_deep_equal(field_codes(errs, 'ip6class[1]'), [ 'invalid_format' ]);
		t.assert_deep_equal(field_codes(errs, 'ip6weight'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'static', ip6weight: 3000000000 }, null), 'ip6weight'), [ 'out_of_range' ]);
	});
});

t.describe('network.interfaces sourcefilter (dhcpv6, ppp, pppoe)', () => {
	t.it('fromUci reads it on the protos whose scripts read it, as null when unset', () => {
		t.assert_false(interfaces.fromUci({ '.name': 'wan6', proto: 'dhcpv6', sourcefilter: '0' }).sourcefilter);
		t.assert_false(interfaces.fromUci({ '.name': 'wan', proto: 'pppoe', sourcefilter: '0' }).sourcefilter);
		t.assert_true(interfaces.fromUci({ '.name': 'wan', proto: 'ppp', sourcefilter: '1' }).sourcefilter);
		t.assert_equal(interfaces.fromUci({ '.name': 'wan6', proto: 'dhcpv6' }).sourcefilter, null);
		t.assert_false(exists(interfaces.fromUci({ '.name': 'lan', proto: 'static', sourcefilter: '0' }), 'sourcefilter'));
	});
	t.it('toUci writes it only for those protos', () => {
		t.assert_equal(interfaces.toUci({ proto: 'dhcpv6', sourcefilter: false }).sourcefilter, '0');
		t.assert_equal(interfaces.toUci({ proto: 'pppoe', sourcefilter: true }).sourcefilter, '1');
		t.assert_false(exists(interfaces.toUci({ proto: 'static', sourcefilter: false }), 'sourcefilter'));
	});
});

t.describe('network.interfaces proto scope', () => {
	let codes = (errs, field) => map(filter(errs, (e) => e.field == field), (e) => e.code);

	t.it('fromUci hides what the proto does not take, and reads the core options on every proto', () => {
		let st = interfaces.fromUci({ '.name': 'lan', proto: 'static', ipaddr: [ '10.0.0.1/24' ],
			hostname: 'h', peerdns: '0', listen_port: '51820', metric: '7', defaultroute: '0',
			delegate: '0', ip4table: '4207', ip6table: 'main' });
		t.assert_false(exists(st, 'hostname'));
		t.assert_false(exists(st, 'peerdns'));
		t.assert_false(exists(st, 'listen_port'));
		t.assert_equal(st.metric, 7);
		t.assert_false(st.defaultroute);
		t.assert_false(st.delegate);
		t.assert_equal(st.ip4table, '4207');
		t.assert_equal(st.ip6table, 'main');
		let dh = interfaces.fromUci({ '.name': 'wan', proto: 'dhcp', ipaddr: '10.0.0.9', netmask: '255.0.0.0' });
		t.assert_false(exists(dh, 'ipaddr'));
		t.assert_false(exists(dh, 'ipaddrs'));
		t.assert_false(exists(dh, 'netmask'));
		t.assert_false(exists(dh, 'broadcast'));
		t.assert_equal(dh.broadcast_flag, null);
	});
	t.it('reads uci broadcast as an address on static and as broadcast_flag on dhcp', () => {
		let dh = interfaces.fromUci({ '.name': 'wan', proto: 'dhcp', broadcast: '1' });
		t.assert_true(dh.broadcast_flag);
		t.assert_false(exists(dh, 'broadcast'));
		let st = interfaces.fromUci({ '.name': 'lan', proto: 'static', ipaddr: [ '10.0.0.1/24' ], broadcast: '10.0.0.255' });
		t.assert_equal(st.broadcast, '10.0.0.255');
		t.assert_false(exists(st, 'broadcast_flag'));
		t.assert_equal(interfaces.toUci({ proto: 'dhcp', broadcast_flag: false }).broadcast, '0');
		t.assert_equal(interfaces.toUci({ proto: 'dhcp', broadcast_flag: true }).broadcast, '1');
	});
	t.it('toUci writes the core options on every proto and drops what the proto does not take', () => {
		let u = interfaces.toUci({ proto: 'static', ipaddrs: [ '10.0.0.1/24' ], metric: 7,
			defaultroute: false, delegate: false, ip4table: '4207', hostname: 'h', listen_port: 51820 });
		t.assert_equal(u.metric, '7');
		t.assert_equal(u.defaultroute, '0');
		t.assert_equal(u.delegate, '0');
		t.assert_equal(u.ip4table, '4207');
		t.assert_false(exists(u, 'hostname'));
		t.assert_false(exists(u, 'listen_port'));
	});
	t.it('accepts each field on the protos whose scripts read it', () => {
		for (let body in [
			{ proto: 'pppoe', peerdns: false, reqprefix: '56', sourcefilter: false },
			{ proto: 'ppp', peerdns: false, reqprefix: 'auto', sourcefilter: true },
			{ proto: 'wwan', peerdns: false, mtu: 1400, metric: 3 },
			{ proto: 'dhcpv6', clientid: '000100011234', peerdns: false, ip6prefix: '2001:db8::/56' },
			{ proto: 'dhcp', clientid: '01aabbccddeeff', hostname: 'h', broadcast_flag: true },
			{ proto: 'none', metric: 1, delegate: false, ip4table: 'main' },
		])
			t.assert_deep_equal(filter(interfaces.validate(body, null), (e) => e.code == 'conflict'), [], body.proto);
	});
	t.it('refuses a field the proto does not take with conflict, and lets null through', () => {
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'dhcp', netmask: '255.255.255.0' }, null), 'netmask'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'dhcp', listen_port: 51820 }, null), 'listen_port'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'static', ip6addrs: [ 'fd00::1/64' ], hostname: 'h' }, null), 'hostname'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'wwan', sourcefilter: false }, null), 'sourcefilter'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'dhcp', listen_port: 0 }, null), 'listen_port'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate({ proto: 'dhcp', netmask: null }, null), 'netmask'), []);
		t.assert_equal(interfaces.validate({ proto: 'dhcp', netmask: '255.255.255.0' }, null)[0].message,
		               'applies only when proto is static; send null or leave it out');
	});
	t.it('lets an empty string or list through, and stores nothing for it', () => {
		let body = { proto: 'dhcp', ipaddrs: [], netmask: '', addresses: [], private_key: '' };
		t.assert_deep_equal(filter(interfaces.validate(body, null), (e) => e.code == 'conflict'), []);
		let u = interfaces.toUci(body);
		for (let k in [ 'ipaddr', 'netmask', 'addresses', 'private_key' ])
			t.assert_false(exists(u, k), k);
	});
	t.it('on a proto uapi does not model, reads what uci stores and refuses the proto only where a write names it', () => {
		let v = interfaces.fromUci({ '.name': 'henet', proto: '6in4', ipaddr: '192.0.2.1', ip6addr: '2001:db8::2/64',
			ip6prefix: '2001:db8:1::/48', nohostroute: '1', metric: '3' });
		t.assert_equal(v.ipaddr, '192.0.2.1');
		t.assert_deep_equal(v.ip6addrs, [ '2001:db8::2/64' ]);
		t.assert_deep_equal(v.ip6prefix, [ '2001:db8:1::/48' ]);
		t.assert_true(v.nohostroute);
		t.assert_equal(v.metric, 3);
		for (let k in [ 'hostname', 'listen_port', 'netmask', 'has_private_key', 'broadcast_flag' ])
			t.assert_false(exists(v, k), k);
		let body = { proto: '6in4', ipaddrs: [ '192.0.2.1' ], ip6prefix: [ '2001:db8:1::/48' ], nohostroute: true };
		t.assert_deep_equal(filter(interfaces.validate(body, null), (e) => e.code == 'conflict'), []);
		let u = interfaces.toUci(body);
		t.assert_equal(u.ipaddr, '192.0.2.1');
		t.assert_deep_equal(interfaces.toUci({ proto: 'static', ipaddrs: [ '192.0.2.1/24' ] }).ipaddr, [ '192.0.2.1/24' ]);
		t.assert_equal(u.ip6prefix, '2001:db8:1::/48');
		t.assert_equal(u.nohostroute, '1');
		t.assert_deep_equal(codes(interfaces.validate({ proto: '6in4', broadcast_flag: true }, null), 'broadcast_flag'), [ 'conflict' ]);
		t.assert_deep_equal(codes(interfaces.validate(body, null, null, body), 'proto'), [ 'not_in_enum' ]);
		t.assert_deep_equal(codes(interfaces.validate(body, null, 'henet', { mtu: 1400 }), 'proto'), []);
	});
	t.it('refuses a PUT of a 6in4 read, and a PATCH of either kind keeps the options of its handler', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { network: {
			henet: { '.type': 'interface', '.anonymous': false, proto: '6in4', peeraddr: '192.0.2.1',
			         ip6prefix: '2001:db8:46::/48' },
		} } });
		let sent = { ...ifh.get_one(c, ctx, 'henet').body };
		for (let k in [ 'id', 'managed', 'ipaddr', 'has_private_key', 'runtime' ]) delete sent[k];
		let put = ifh.replace(c, ctx, 'henet', sent);
		t.assert_equal(put.status, 422);
		t.assert_deep_equal(map(put.body.errors, (e) => e.field + ':' + e.code), [ 'proto:not_in_enum' ]);
		t.assert_equal(c._state.uci.network.henet.peeraddr, '192.0.2.1');

		t.assert_equal(ifh.patch(c, ctx, 'henet', { mtu: 1400 }).status, 200);
		t.assert_equal(c._state.uci.network.henet.mtu, '1400');
		t.assert_equal(ifh.patch(c, { ...ctx, json_patch: true }, 'henet',
			[ { op: 'replace', path: '/mtu', value: 1380 } ]).status, 200);
		t.assert_equal(c._state.uci.network.henet.mtu, '1380');
		t.assert_equal(c._state.uci.network.henet.peeraddr, '192.0.2.1');
	});
	// config_generate writes such a wan on an LTE router, and netifd takes it.
	t.it('a stored qmi wan is no error: a PATCH of another field passes, the sweep skips it, and a request for qmi is refused', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { network: {
			wan: { '.type': 'interface', '.anonymous': false, proto: 'qmi', device: '/dev/cdc-wdm0',
			       apn: 'internet', pdptype: 'ipv4' },
			lan: { '.type': 'interface', '.anonymous': false, proto: 'dhcp', device: 'br-lan' },
		} } });
		t.assert_deep_equal(ifh.sweep(c), []);
		t.assert_equal(ifh.patch(c, ctx, 'wan', { metric: 10 }).status, 200);
		t.assert_deep_equal([ c._state.uci.network.wan.metric, c._state.uci.network.wan.apn, c._state.uci.network.wan.pdptype ],
		                    [ '10', 'internet', 'ipv4' ]);
		for (let id in [ 'wan', 'lan' ]) {
			let r = ifh.patch(c, ctx, id, { proto: 'qmi' });
			t.assert_equal(r.status, 422, id);
			t.assert_deep_equal(map(r.body.errors, (e) => e.field + ':' + e.code), [ 'proto:not_in_enum' ], id);
		}
		t.assert_equal(c._state.uci.network.lan.proto, 'dhcp');
	});
	t.it('on a proto that uapi does not model, stores one value as an option and refuses several where the handler reads one', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		const HANDLERS = { '6in4': { validate: { ipaddr: 'string', ip6addr: 'string', ip6prefix: 'list(string)' } } };
		let box = (extra, handlers) => ubus.stub({ ubus: { 'network get_proto_handlers': handlers ?? HANDLERS }, uci: { network: {
			henet: { '.type': 'interface', '.anonymous': false, proto: '6in4', peeraddr: '192.0.2.9', ...extra },
		} } });
		let fields = (r) => map(r.body?.errors ?? [], (e) => e.field + ':' + e.code);
		let listed = (c) => map(filter(ifh.sweep(c), (s) => s.id == 'henet'),
			(s) => map(filter(s.errors, (e) => e.field != 'proto'), (e) => e.field + ':' + e.code));

		let c = box({ ipaddr: '192.0.2.1' });
		t.assert_equal(ifh.patch(c, ctx, 'henet', { ipaddrs: [ '192.0.2.2' ], ip6addrs: [ '2001:db8::2/64' ] }).status, 200);
		t.assert_equal(c._state.uci.network.henet.ipaddr, '192.0.2.2');
		t.assert_equal(c._state.uci.network.henet.ip6addr, '2001:db8::2/64');
		t.assert_deep_equal(fields(ifh.patch(c, ctx, 'henet', { ipaddrs: [ '192.0.2.2', '192.0.2.3' ] })), [ 'ipaddrs:conflict' ]);
		t.assert_equal(c._state.uci.network.henet.ipaddr, '192.0.2.2');
		t.assert_equal(ifh.patch(c, ctx, 'henet', { ip6prefix: [ '2001:db8:1::/48', '2001:db8:2::/48' ] }).status, 200);
		t.assert_deep_equal(c._state.uci.network.henet.ip6prefix, [ '2001:db8:1::/48', '2001:db8:2::/48' ]);
		t.assert_deep_equal(listed(c), []);

		c = box({ ipaddr: [ '192.0.2.1' ] });
		t.assert_deep_equal(listed(c), [ [ 'ipaddrs:conflict' ] ]);
		t.assert_equal(ifh.patch(c, ctx, 'henet', { mtu: 1400 }).status, 422);
		t.assert_deep_equal(c._state.uci.network.henet.ipaddr, [ '192.0.2.1' ]);
		t.assert_equal(ifh.patch(c, ctx, 'henet', { ipaddrs: [ '192.0.2.1' ] }).status, 200);
		t.assert_equal(c._state.uci.network.henet.ipaddr, '192.0.2.1');
		t.assert_deep_equal(listed(c), []);

		c = box({ ipaddr: [ '192.0.2.1', '192.0.2.3' ] });
		t.assert_deep_equal(listed(c), [ [ 'ipaddrs:conflict' ] ]);
		t.assert_equal(ifh.patch(c, ctx, 'henet', { mtu: 1400 }).status, 422);

		let jp = { ...ctx, json_patch: true };
		c = box({ ipaddr: '192.0.2.1' });
		t.assert_equal(ifh.patch(c, jp, 'henet', [ { op: 'replace', path: '/ipaddrs', value: [ '192.0.2.4' ] } ]).status, 200);
		t.assert_equal(c._state.uci.network.henet.ipaddr, '192.0.2.4');
		t.assert_deep_equal(fields(ifh.patch(c, jp, 'henet', [ { op: 'add', path: '/ipaddrs/-', value: '192.0.2.5' } ])), [ 'ipaddrs:conflict' ]);
		c = box({ ipaddr: [ '192.0.2.1' ] });
		t.assert_equal(ifh.patch(c, jp, 'henet', [ { op: 'replace', path: '/ipaddrs/0', value: '192.0.2.1' } ]).status, 200);
		t.assert_equal(c._state.uci.network.henet.ipaddr, '192.0.2.1');

		c = box({}, {});
		t.assert_equal(ifh.patch(c, ctx, 'henet', { ipaddrs: [ '192.0.2.2', '192.0.2.3' ] }).status, 200);
		t.assert_deep_equal(c._state.uci.network.henet.ipaddr, [ '192.0.2.2', '192.0.2.3' ]);
	});
	t.it('a PATCH that sends back the address of a static interface keeps the form that uci holds', () => {
		let ifh = handler.make(interfaces, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let ctx = { request_id: "01hx0000000000000000000000" };
		let c = ubus.stub({ uci: { network: {
			lan2: { '.type': 'interface', '.anonymous': false, proto: 'static', ipaddr: '192.0.2.1/24' },
		} } });
		t.assert_equal(ifh.patch(c, ctx, 'lan2', { ipaddrs: [ '192.0.2.1/24' ] }).status, 200);
		t.assert_equal(c._state.uci.network.lan2.ipaddr, '192.0.2.1/24');
	});
	t.it('checks only what the request named, and never the read-only twins', () => {
		let merged = { proto: 'dhcp', ipaddr: '10.0.0.1', ipaddrs: [ '10.0.0.1/24' ], netmask: 'junk', has_private_key: true };
		t.assert_deep_equal(interfaces.validate(merged, null, 'lan', { proto: 'dhcp' }), []);
		t.assert_deep_equal(codes(interfaces.validate(merged, null, 'lan', { ipaddrs: [ '10.0.0.1/24' ] }), 'ipaddrs'), [ 'conflict' ]);
		t.assert_deep_equal(interfaces.validate({ proto: 'dhcp', ipaddr: '10.0.0.1', has_private_key: false }, null), []);
	});
	t.it('accepts the prefix form of reqprefix, and checks it as a prefix', () => {
		t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'dhcpv6', reqprefix: '2001:db8::/56' }, null), 'reqprefix'), []);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'dhcpv6', reqprefix: 'abc::/999' }, null), 'reqprefix'), [ 'invalid_format' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { proto: 'dhcpv6', reqprefix: 'foo/56' }, null), 'reqprefix'), [ 'invalid_format' ]);
	});
	t.it('agrees with the published conditionals: a read never carries a field they set to null', () => {
		let full = { '.name': 'x', ipaddr: [ '10.0.0.1/24' ], ip6addr: [ 'fd00::1/64' ], netmask: '255.255.255.0',
			broadcast: '1', gateway: '10.0.0.254', ip6gw: 'fd00::fe', ip6prefix: 'fd00:1::/48', hostname: 'h',
			clientid: '01aa', reqprefix: 'auto', reqaddress: 'try', sourcefilter: '0', peerdns: '0',
			private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=', listen_port: '51820',
			addresses: [ '10.9.0.1/24' ], nohostroute: '1', client: '1', ovpnproto: 'udp', remote: [ 'a.example' ],
			ca: '/etc/openvpn/ca.pem', key: '/etc/openvpn/k.pem', username: 'u', password: 'pw' };
		let checked = 0;
		for (let proto in interfaces.schema_properties.proto["x-uapi-write"].enum) {
			let view = interfaces.fromUci({ ...full, proto }, null);
			for (let c in interfaces.openapi_conditional) {
				let others = c.if?.properties?.proto?.enum;
				if (type(others) != "array" || index(others, proto) == -1) continue;
				for (let field in c.then.properties) {
					t.assert_false(exists(view, field), sprintf("%s read on proto %s", field, proto));
					checked++;
				}
			}
		}
		t.assert_true(checked > 0);
	});
});

// The values that netifd reads differently from a plain decimal or a single entry: uci's
// blob.c parses INT32 options with strtol base 0 and splits a scalar ARRAY option into words.
t.describe('network.interfaces reads as netifd does', () => {
	t.it('reads the INT32 options in hex and octal, and drops what netifd drops', () => {
		let v = interfaces.fromUci({ '.name': 'x', proto: 'static', metric: '0x10', ip6assign: '0x40',
			ip6weight: '010', mtu: '0X578' });
		t.assert_equal(v.metric, 16);
		t.assert_equal(v.ip6assign, 64);
		t.assert_equal(v.ip6weight, 8);
		t.assert_equal(v.mtu, 1400);
		let bad = interfaces.fromUci({ '.name': 'x', proto: 'static', metric: '16 ', mtu: '08', ip6assign: '' });
		t.assert_equal(bad.metric, null);
		t.assert_equal(bad.mtu, null);
		t.assert_equal(bad.ip6assign, null);
	});
	t.it('reads a scalar list option as its whitespace-separated words', () => {
		let st = interfaces.fromUci({ '.name': 'x', proto: 'static', ipaddr: '10.0.0.1/24 10.0.0.2/24',
			ip6addr: 'fd00::1/64\tfd00::2/64', dns: '192.0.2.1 192.0.2.2' });
		t.assert_deep_equal(st.ipaddrs, [ '10.0.0.1/24', '10.0.0.2/24' ]);
		t.assert_equal(st.ipaddr, '10.0.0.1/24');
		t.assert_deep_equal(st.ip6addrs, [ 'fd00::1/64', 'fd00::2/64' ]);
		t.assert_deep_equal(st.dns, [ '192.0.2.1', '192.0.2.2' ]);
		let wg = interfaces.fromUci({ '.name': 'x', proto: 'wireguard', addresses: '10.9.0.1/24 fd00:9::1/64' });
		t.assert_deep_equal(wg.addresses, [ '10.9.0.1/24', 'fd00:9::1/64' ]);
		t.assert_equal(interfaces.fromUci({ '.name': 'x', proto: 'static', ipaddr: '' }).ipaddrs, null);
	});
});

t.describe('firewall.redirects reflection', () => {
	t.it('fromUci surfaces reflection as null when uci has nothing set (preserves daemon default on PATCH)', () => {
		let r = redirects.fromUci({
			'.name': 'r1', '.anonymous': false,
			target: 'DNAT', src: 'wan', dest_port: '443',
		});
		t.assert_equal(r.reflection, null);
		t.assert_equal(r.reflection_src, null);
	});
	t.it('fromUci respects explicit reflection=0 and reflection_src=external', () => {
		let r = redirects.fromUci({
			'.name': 'r2', '.anonymous': false,
			target: 'DNAT', src: 'wan',
			reflection: '0', reflection_src: 'external',
		});
		t.assert_false(r.reflection);
		t.assert_equal(r.reflection_src, 'external');
	});
	t.it('toUci passes through reflection bits', () => {
		let u = redirects.toUci({
			match: { src_zone: 'wan' }, target: 'DNAT',
			reflection: false, reflection_src: 'external',
		});
		t.assert_equal(u.reflection, '0');
		t.assert_equal(u.reflection_src, 'external');
	});
	t.it('validate rejects bad reflection_src', () => {
		let errs = full_validate(redirects, {
			match: { src_zone: 'wan' }, target: 'DNAT',
			reflection_src: 'wat',
		}, null);
		let found = false;
		for (let e in errs)
			if (e.field == 'reflection_src' && e.code == 'not_in_enum') { found = true; break; }
		t.assert_true(found);
	});
});

let unbound = loadfile('src/resources/unbound.server.uc')();

t.describe('unbound.server parity additions', () => {
	t.it('fromUci surfaces manual_conf etc. as null when uci has nothing set', () => {
		let r = unbound.fromUci({ '.name': 'ub_main' });
		t.assert_equal(r.manual_conf, null);
		t.assert_equal(r.extended_stats, null);
		t.assert_equal(r.interface_auto, null);
		t.assert_equal(r.localservice, null);
		t.assert_equal(r.hide_binddata, null);
	});

	t.it('fromUci surfaces explicit uci values normally', () => {
		let r = unbound.fromUci({
			'.name': 'ub_main',
			manual_conf: '1', interface_auto: '0', localservice: '0',
		});
		t.assert_true(r.manual_conf);
		t.assert_false(r.interface_auto);
		t.assert_false(r.localservice);
	});
	t.it('toUci serializes new fields', () => {
		let u = unbound.toUci({
			manual_conf: true, extended_stats: true,
			interface_auto: false, num_threads: 4,
			rebind_protection: 2, domain_type: 'static',
			ttl_min: 60, domain: 'lan',
		});
		t.assert_equal(u.manual_conf, '1');
		t.assert_equal(u.extended_stats, '1');
		t.assert_equal(u.interface_auto, '0');
		t.assert_equal(u.num_threads, '4');
		t.assert_equal(u.rebind_protection, '2');
		t.assert_equal(u.domain_type, 'static');
		t.assert_equal(u.ttl_min, '60');
		t.assert_equal(u.domain, 'lan');
	});
	// unbound.sh tests the number with -gt, so a stored 9 is no error, and a request takes 0 to 2.
	t.it('a request takes rebind_protection 0, 1 or 2, and a stored other number is no error', () => {
		t.assert_deep_equal(map(full_validate(unbound, { rebind_protection: '9' }), (e) => [ e.field, e.code ]),
		                    [ [ 'rebind_protection', 'not_in_enum' ] ]);
		t.assert_deep_equal(handler.check_schema_types(unbound.schema_properties, { rebind_protection: '9' }), []);
		t.assert_equal(length(handler.check_schema_types(unbound.schema_properties, { rebind_protection: 'x' })), 1);
	});
	t.it('validate rejects bad domain_type enum', () => {
		let errs = unbound.validate({ domain_type: 'bogus' });
		t.assert_equal(errs[0].field, 'domain_type');
		t.assert_equal(errs[0].code, 'not_in_enum');
	});
	t.it('validate bounds num_threads', () => {
		let errs = full_validate(unbound, { num_threads: 200 }, null);
		t.assert_equal(errs[0].field, 'num_threads');
		t.assert_equal(errs[0].code, 'out_of_range');
	});
});

t.describe('network.interfaces ipaddr / ipaddrs (uci option vs list forms)', () => {
	t.it('fromUci: option ipaddr (string) surfaces in both ipaddr and ipaddrs', () => {
		let r = interfaces.fromUci({
			'.name': 'lan', '.anonymous': false,
			proto: 'static', ipaddr: '192.168.1.1', netmask: '255.255.255.0',
		});
		t.assert_equal(r.ipaddr, '192.168.1.1');
		t.assert_deep_equal(r.ipaddrs, ['192.168.1.1']);
	});

	t.it('fromUci: list ipaddr surfaces first in ipaddr, full list in ipaddrs', () => {
		let r = interfaces.fromUci({
			'.name': 'loopback', '.anonymous': false,
			proto: 'static',
			ipaddr: ['127.0.0.1/8', '127.0.0.2/8'],
		});
		t.assert_equal(r.ipaddr, '127.0.0.1/8');
		t.assert_deep_equal(r.ipaddrs, ['127.0.0.1/8', '127.0.0.2/8']);
	});

	t.it('fromUci: missing ipaddr returns null/[]', () => {
		let r = interfaces.fromUci({
			'.name': 'wan6', '.anonymous': false, proto: 'dhcpv6', device: 'eth1',
		});
		t.assert_equal(r.ipaddr, null);
		t.assert_equal(r.ipaddrs, null);
	});

	t.it('toUci: ipaddrs list takes precedence and writes a uci list', () => {
		let u = interfaces.toUci({
			proto: 'static',
			ipaddrs: ['192.168.1.1', '192.168.1.2'],
			ipaddr: 'IGNORED',
		});
		t.assert_deep_equal(u.ipaddr, ['192.168.1.1', '192.168.1.2']);
	});

	// `ipaddr` is read-only from v3: it is the first entry of the uci list, and a body
	// carrying it writes nothing. `ipaddrs` is the only write name.
	t.it('toUci: a bare ipaddr is ignored, since only ipaddrs writes', () => {
		let u = interfaces.toUci({ proto: 'static', ipaddr: '192.168.1.1' });
		t.assert_equal(u.ipaddr, null);
	});

	t.it('validate: ipaddrs with bad entries reports per-index invalid_format', () => {
		let errs = interfaces.validate({
			proto: 'static',
			ipaddrs: ['192.168.1.1', '999.0.0.0'],
		});
		let found = false;
		for (let e in errs)
			if (e.field == 'ipaddrs[1]' && e.code == 'invalid_format') { found = true; break; }
		t.assert_true(found);
	});

	t.it('validate: static proto with no ipaddrs reports required', () => {
		let errs = interfaces.validate({ proto: 'static', device: 'eth0' });
		let found = false;
		for (let e in errs)
			if (e.field == 'ipaddrs' && e.code == 'required') { found = true; break; }
		t.assert_true(found);
	});
});

t.describe('firewall.redirects mark match', () => {
	t.it('round-trips match.mark and omits it when absent', () => {
		let json = redirects.fromUci({
			'.name': 'r1', '.anonymous': false, '.type': 'redirect',
			target: 'DNAT', src: 'wan', mark: '!0x1/0xff',
		});
		t.assert_equal(json.match.mark, '!0x1/0xff');
		t.assert_equal(redirects.toUci(json).mark, '!0x1/0xff');

		let bare = redirects.fromUci({ '.name': 'r2', '.anonymous': false, '.type': 'redirect' });
		t.assert_equal(bare.match.mark, null);
		t.assert_equal(redirects.toUci(bare).mark, null);
	});

	t.it('rejects a mark past the 32-bit ceiling', () => {
		let errs = redirects.validate(
			{ target: 'DNAT', match: { src_zone: 'wan', mark: '4294967296' } }, null);
		let e = filter(errs, function(x) { return x.field == "match.mark"; });
		t.assert_equal(e[0].code, "out_of_range");
	});
});

// fw4 rewrites to dest_ip on a DNAT rather than matching on it, and returns
// before emitting anything if it is negated or carries a non-contiguous mask.
t.describe('firewall.redirects DNAT dest_ip', () => {
	// target defaults to DNAT in fromUci but validate reads the raw body, so a
	// request that omits it has to take the same branch.
	t.it('refuses a negated or non-contiguously masked dest_ip, target given or not', () => {
		for (let dip in ['!192.168.1.10', '10.0.0.0/255.0.255.0']) {
			for (let body in [{ target: 'DNAT', match: { src_zone: 'wan', dest_ip: dip } },
			                  { match: { src_zone: 'wan', dest_ip: dip } }]) {
				let e = filter(redirects.validate(body, null),
				               function(x) { return x.field == "match.dest_ip"; });
				t.assert_equal(e[0].code, "invalid_format");
			}
		}
	});

	t.it('keeps the forms fw4 rewrites to', () => {
		for (let dip in ['192.168.1.10', '10.0.0.0/255.255.0.0', '10.0.0.0/8'])
			t.assert_equal(length(redirects.validate(
				{ target: 'DNAT', match: { src_zone: 'wan', dest_ip: [dip] } }, null)), 0);
	});

	// On an SNAT redirect dest_ip is an ordinary match, where fw4 renders both
	// a negation and a non-contiguous mask.
	t.it('leaves dest_ip alone when the target is not DNAT', () => {
		for (let dip in ['!10.0.0.1', '10.0.0.0/255.0.255.0']) {
			let e = filter(redirects.validate({ target: 'SNAT',
				match: { src_zone: 'lan', dest_zone: 'wan', src_dip: '1.2.3.4', dest_ip: [dip] } }, null),
				function(x) { return x.field == "match.dest_ip"; });
			t.assert_equal(length(e), 0);
		}
	});
});

// Same widening as firewall.rules: fw4 keeps a port match only on tcp or udp,
// and a redirect gets no ensure_tcpudp rewrite to save a wildcard.
t.describe('firewall.redirects ports and protocol wildcards', () => {
	function gate(protos, m) {
		let body = { target: 'DNAT', match: { src_zone: 'wan', proto: protos, ...m } };
		return length(filter(redirects.validate(body, null),
		                     function(x) { return x.field == "match.proto"; })) == 0;
	}

	t.it('refuses a port beside any protocol that would lose it', () => {
		for (let p in [['tcp'], ['udp'], ['tcpudp'], ['tcp', 'udp']])
			t.assert_true(gate(p, { src_dport: '8443' }));
		for (let p in [['gre'], ['icmp'], ['tcp', 'gre'], ['all'], ['any'], ['*']])
			t.assert_false(gate(p, { src_dport: '8443' }));
	});

	t.it('leaves a protocol alone when no port is matched', () => {
		for (let p in [['gre'], ['all'], ['tcp', 'gre']])
			t.assert_true(gate(p, {}));
	});
});

t.describe('firewall.redirects SNAT', () => {
	// fw4's snat branch bails out unless the section names a real destination
	// zone and carries a src_dip to rewrite to, and refuses a negated one. Each
	// of those produces a section the router silently drops.
	t.it('accepts SNAT once fw4 requirements are met', () => {
		let errs = full_validate(redirects,
			{ target: 'SNAT', match: { src_zone: 'lan', dest_zone: 'wan',
			                           src_dip: '192.168.1.7' } }, null);
		t.assert_equal(length(errs), 0);
	});

	t.it('refuses SNAT where firewall4 would drop the section', () => {
		let cases = [
			{ f: "match.src_dip",   m: { src_zone: 'lan', dest_zone: 'wan' } },
			{ f: "match.dest_zone", m: { src_zone: 'lan', src_dip: '192.168.1.7' } },
			{ f: "match.dest_zone", m: { src_zone: 'lan', dest_zone: '*', src_dip: '192.168.1.7' } },
			{ f: "match.src_dip",   m: { src_zone: 'lan', dest_zone: 'wan', src_dip: '!192.168.1.7' } },
			{ f: "match.src_dip",   m: { src_zone: 'lan', dest_zone: 'wan',
			                             src_dip: '10.0.0.0/255.0.255.0' } },
		];
		for (let c in cases) {
			let errs = redirects.validate({ target: 'SNAT', match: c.m }, null);
			t.assert_equal(length(filter(errs, function(e) { return e.field == c.f; })), 1);
		}
	});

	// src_dip was unmodelled, so PUT's full-replace deleted it and firewall4
	// then discarded a working section. It has to survive a read-modify-write.
	t.it('round-trips src_dip instead of dropping it', () => {
		let u = redirects.toUci(redirects.fromUci({
			'.name': 'r1', '.anonymous': false, '.type': 'redirect',
			target: 'SNAT', src: 'lan', dest: 'wan', src_dip: '192.168.1.7',
		}));
		t.assert_equal(u.src_dip, '192.168.1.7');
		t.assert_equal(u.target, 'SNAT');
	});

	// fw4 reads src_dip on the DNAT path too, as the external address for NAT
	// reflection, so modelling it fixes the same data loss there.
	t.it('keeps src_dip on a DNAT reflection section', () => {
		let body = { target: 'DNAT', match: { src_zone: 'wan', src_dport: '80',
		                                      src_dip: '203.0.113.5', dest_ip: '10.0.0.1' } };
		t.assert_equal(length(full_validate(redirects, body, null)), 0);
		t.assert_equal(redirects.toUci(body).src_dip, '203.0.113.5');
	});

	t.it('still accepts DNAT and the DNAT default', () => {
		let body = { match: { src_zone: 'wan', src_dport: '80', dest_ip: '10.0.0.1' } };
		t.assert_equal(length(full_validate(redirects, body, null)), 0);
		body.target = 'DNAT';
		t.assert_equal(length(full_validate(redirects, body, null)), 0);
	});
});

// Both messages stated enum sets their constants contradict: `protocol` advertised
// `auto`, which the validator rejects, and omitted three values it accepts, while
// `resource_limits` omitted the accepted `default`. Derived now, so a new enum value
// cannot leave the message behind.
t.describe('unbound.server enum messages match what is accepted', () => {
	let srv = loadfile('src/resources/unbound.server.uc')();
	function message_for(field, bad) {
		let body = { [field]: bad };
		for (let e in srv.validate(body, null) ?? [])
			if (e.field == field && e.code == "not_in_enum") return e.message;
		return null;
	}

	function every_named_value_is_accepted(field, msg) {
		let listed = split(replace(msg, "must be one of ", ""), ", ");
		for (let v in listed) {
			let errs = srv.validate({ [field]: v }, null) ?? [];
			for (let e in errs)
				if (e.field == field && e.code == "not_in_enum") return false;
		}
		return true;
	}

	t.it('protocol no longer advertises a value it rejects', () => {
		let msg = message_for("protocol", "nonsense");
		t.assert_true(msg != null);
		t.assert_false(index(msg, "auto") >= 0);
		t.assert_true(every_named_value_is_accepted("protocol", msg));
	});

	t.it('resource_limits names every value it accepts, including default', () => {
		let msg = message_for("resource_limits", "nonsense");
		t.assert_true(index(msg, "default") >= 0);
		t.assert_true(every_named_value_is_accepted("resource_limits", msg));
	});
});

// Three fields wrote a uci key their daemon never reads, so the value never reached the
// device: lldpd reads `lldp_capability_advertisements` (lldpd.init:228), unbound reads
// `validator` (unbound.sh:1352), and snmpd reads `sysService` singular (snmpd.init:36,
// a typo uapi inherited from upstream's own sample config). Each now writes the key its
// daemon reads, and still reads the old one when the new is absent, or an upgrade would
// silently drop whatever the operator had set and report the default instead.
t.describe('fields repointed at the uci key their daemon actually reads', () => {
	let lldpd = loadfile('src/resources/lldpd.config.uc')();
	let unbound = loadfile('src/resources/unbound.server.uc')();
	let snmpd = loadfile('src/resources/snmpd.system.uc')();

	t.it('lldpd writes lldp_capability_advertisements', () => {
		t.assert_equal(lldpd.toUci({ lldp_capabilities: false }).lldp_capability_advertisements, '0');
		// The legacy key is emitted as an empty array, which is uci's "no such option":
		// it has to be in the write set or nothing ever deletes it from an upgraded box.
		t.assert_deep_equal(lldpd.toUci({ lldp_capabilities: false }).lldp_capabilities, []);
	});
	t.it('lldpd still reads a section carrying only the old key', () => {
		let v = lldpd.fromUci({ '.name': 'cfg', '.type': 'lldpd', lldp_capabilities: '0' }, null);
		t.assert_false(v.lldp_capabilities);
	});
	t.it('lldpd prefers the real key when both are present', () => {
		let v = lldpd.fromUci({ '.name': 'cfg', '.type': 'lldpd',
		                        lldp_capabilities: '1',
		                        lldp_capability_advertisements: '0' }, null);
		t.assert_false(v.lldp_capabilities);
	});

	t.it('unbound writes validator', () => {
		t.assert_equal(unbound.toUci({ dnssec_enabled: true }).validator, '1');
		t.assert_deep_equal(unbound.toUci({ dnssec_enabled: true }).dnssec_enabled, []);
	});
	t.it('unbound still reads a section carrying only the old key', () => {
		let v = unbound.fromUci({ '.name': 'ub', '.type': 'unbound', dnssec_enabled: '1' }, null);
		t.assert_true(v.dnssec_enabled);
	});

	t.it('snmpd writes sysService, singular', () => {
		t.assert_equal(snmpd.toUci({ sys_services: 72 }).sysService, '72');
		t.assert_deep_equal(snmpd.toUci({ sys_services: 72 }).sysServices, []);
	});
	t.it('snmpd still reads a section carrying only the plural', () => {
		let v = snmpd.fromUci({ '.name': 'c', '.type': 'system', sysServices: '72' }, null);
		t.assert_equal(v.sys_services, 72);
	});
});

// Clearing a repointed field has to clear the legacy key too. Without that the legacy key
// is never in the footprint diff_apply_patch deletes from, so the fallback read resurrects
// it: the 200 said false, the next GET said true, and the daemon had it off. Three answers,
// two of them wrong.
t.describe('clearing a repointed field clears the legacy key with it', () => {
	let ubus4 = require('bus');
	let handler4 = require('handler');
	let fx4 = require('resource_fixtures');
	let unbound4 = loadfile('src/resources/unbound.server.uc')();
	function tx4() {
		return { acquire: function() { return {}; }, release: function() {},
		         reload: function() { return null; }, check_services: function() { return null; },
		         wg_apply: function() { return null; }, wg_reconcile: function() { return null; } };
	}
	function c4() { return { request_id: "01hx0000000000000000000000" }; }
	function legacy_box() {
		let u = fx4.world();
		u.unbound = { ub: { '.anonymous': false, '.type': 'unbound', dnssec_enabled: '1' } };
		return ubus4.stub({ uci: u });
	}
	let h4 = handler4.make_singleton(unbound4, { tx: tx4() });

	t.it('an untouched box still reports the operator value', () => {
		t.assert_true(h4.get(legacy_box(), c4()).body.dnssec_enabled);
	});
	t.it('clearing it removes both keys, and the next read agrees with the write', () => {
		let c = legacy_box();
		let r = h4.patch(c, c4(), { dnssec_enabled: null });
		t.assert_equal(r.status, 200);
		t.assert_false(r.body.dnssec_enabled);
		t.assert_equal(c._state.uci.unbound.ub.dnssec_enabled, null);
		t.assert_equal(c._state.uci.unbound.ub.validator, null);
		t.assert_false(h4.get(c, c4()).body.dnssec_enabled);
	});
	t.it('setting it writes the real key and drops the legacy one', () => {
		let c = legacy_box();
		h4.patch(c, c4(), { dnssec_enabled: true });
		t.assert_equal(c._state.uci.unbound.ub.validator, '1');
		t.assert_equal(c._state.uci.unbound.ub.dnssec_enabled, null);
	});
});

// vnstat's init walks `config vnstat` sections and reads a `list interface` inside them
// (vnstat.init:21,28). uapi's `vnstat/interfaces` resource models `config interface`
// sections instead, which nothing reads, so every write to it returned 200 and changed
// nothing the daemon looks at. The working surface is on the singleton, which is already
// the `config vnstat` section.
t.describe('vnstat/config carries the interface list vnstat actually reads', () => {
	let vc = loadfile('src/resources/vnstat.config.uc')();

	t.it('reads the list off the vnstat section', () => {
		let v = vc.fromUci({ '.name': 'cfg', '.type': 'vnstat',
		                     interface: ['br-lan', 'eth0'] }, null);
		t.assert_deep_equal(v.interfaces, ['br-lan', 'eth0']);
	});
	t.it('writes it back as the list, not as sections', () => {
		t.assert_deep_equal(vc.toUci({ interfaces: ['br-lan'] }).interface, ['br-lan']);
	});
	t.it('a single device is still a list', () => {
		let v = vc.fromUci({ '.name': 'cfg', '.type': 'vnstat', interface: 'br-lan' }, null);
		t.assert_deep_equal(v.interfaces, ['br-lan']);
	});
	// Entries are device names as the kernel shows them. The old endpoint took uci
	// interface names, so migrating is a translation (`lan` -> `br-lan`), not a copy.
	t.it('rejects an empty entry, which cannot name a device', () => {
		let errs = vc.validate({ interfaces: ['', 'br-lan'] });
		t.assert_equal(length(errs), 1);
		t.assert_equal(errs[0].field, 'interfaces[0]');
	});
	t.it('accepts a plausible device list', () => {
		t.assert_equal(length(vc.validate({ interfaces: ['br-lan', 'eth0.30'] })), 0);
	});
});

// netifd and the proto scripts read ip6prefix as a list, and LuCI writes a list for wireguard
// and 6in4. A read is always an array, and since v4 a write takes an array too.
t.describe('network.interfaces ip6prefix is a list', () => {
	let read = (v) => interfaces.fromUci({ '.name': 'x', proto: 'static', ip6prefix: v }, null).ip6prefix;
	let write = (v) => interfaces.toUci({ proto: 'static', ip6prefix: v }).ip6prefix;
	t.it('reads a list, a one-entry list and a scalar of words as an array', () => {
		t.assert_deep_equal(read([ 'fd00:1::/48', 'fd00:2::/48' ]), [ 'fd00:1::/48', 'fd00:2::/48' ]);
		t.assert_deep_equal(read([ 'fd00:1::/48' ]), [ 'fd00:1::/48' ]);
		t.assert_deep_equal(read('fd00:1::/48 fd00:2::/48'), [ 'fd00:1::/48', 'fd00:2::/48' ]);
		t.assert_equal(read(''), null);
		t.assert_equal(read(null), null);
	});
	t.it('writes one prefix as a scalar and several as a list, from an array', () => {
		t.assert_deep_equal(write([ 'fd00:1::/48', 'fd00:2::/48' ]), [ 'fd00:1::/48', 'fd00:2::/48' ]);
		t.assert_equal(write([ 'fd00:1::/48' ]), 'fd00:1::/48');
		t.assert_false(exists(interfaces.toUci({ proto: 'static', ip6prefix: [] }), 'ip6prefix'));
	});
	t.it('ignores a string ip6prefix in toUci; the type gate refuses it first', () => {
		t.assert_false(exists(interfaces.toUci({ proto: 'static', ip6prefix: 'fd00:1::/48 fd00:2::/48' }), 'ip6prefix'));
	});
	t.it('checks each prefix, and the type of each entry', () => {
		let body = { proto: 'static', ip6addrs: [ 'fd00::1/64' ] };
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...body, ip6prefix: [ 'fd00:1::/48', 'nope' ] }, null),
		                                'ip6prefix[1]'), [ 'invalid_format' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...body, ip6prefix: [ 'fd00:1::/48', 1 ] }, null),
		                                'ip6prefix[1]'), [ 'invalid_type' ]);
		t.assert_deep_equal(full_validate(interfaces, { ...body, ip6prefix: [ 'fd00:1::/48', 'fd00:2::1' ] }, null), []);
	});
});

// netifd applies a device mtu only from 68 up, and the wireguard handler applies a smaller one that
// leaves the device with no IPv4.
t.describe('network.interfaces mtu floor', () => {
	let body = { proto: 'static', ip6addrs: [ 'fd00::1/64' ] };
	t.it('refuses an mtu below 68 and accepts 68', () => {
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...body, mtu: 67 }, null), 'mtu'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...body, mtu: 0 }, null), 'mtu'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...body, mtu: 68 }, null), 'mtu'), []);
	});
	t.it('reads a stored smaller value as it is', () => {
		t.assert_equal(interfaces.fromUci({ '.name': 'x', proto: 'wireguard', mtu: '60' }, null).mtu, 60);
	});
	t.it('takes 128 to 16384 on ppp and pppoe, which pppd refuses outside, and 68 up elsewhere', () => {
		let codes = (proto, mtu) => field_codes(full_validate(interfaces, { proto, device: 'eth8', mtu }, null), 'mtu');
		for (let proto in [ 'ppp', 'pppoe' ]) {
			t.assert_deep_equal(codes(proto, 127), [ 'out_of_range' ], proto);
			t.assert_deep_equal(codes(proto, 128), [], proto);
			t.assert_deep_equal(codes(proto, 16384), [], proto);
			t.assert_deep_equal(codes(proto, 16385), [ 'out_of_range' ], proto);
		}
		t.assert_deep_equal(codes('dhcp', 100), []);
		t.assert_deep_equal(codes('dhcp', 67), [ 'out_of_range' ]);
		t.assert_deep_equal(codes('wwan', 100), []);
	});
});

// The wireguard handler gives wg `ListenPort=%d` of ucode's int() of the stored value. A name gives
// port 0, which asks the kernel to pick one, as no option does, and wg refuses a port outside 0 to
// 65535 with the whole config, which reads -1.
t.describe('network.interfaces listen_port', () => {
	let wg = { proto: 'wireguard', private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=', addresses: [ '10.9.0.1/24' ] };
	let read = (v) => interfaces.fromUci({ '.name': 'w', proto: 'wireguard', listen_port: v }, null).listen_port;
	t.it('reads the number that int() reads, as the handler gives it to wg', () => {
		let cases = [ [ '51820', 51820 ], [ ' 51820 ', 51820 ], [ '0', 0 ], [ '+443', 443 ], [ '010', 10 ], [ '0x10', 0 ],
		              [ '1194x', 1194 ], [ '12.7', 12 ], [ '65535', 65535 ] ];
		for (let c in cases)
			t.assert_equal(read(c[0]), c[1], c[0]);
	});
	t.it('reads null for a name, a list, an empty value and no option', () => {
		for (let v in [ 'openvpn', 'nosuchservice', [ '51820' ], '', ' ', null ])
			t.assert_equal(read(v), null, v);
	});
	t.it('reads -1 for a number outside 0 to 65535, which wg refuses', () => {
		for (let v in [ '65536', '-1', '4294967297' ])
			t.assert_equal(read(v), -1, v);
	});
	t.it('takes a write of an interface that stores a name, and a PATCH that switches to wireguard over one', () => {
		for (let v in [ 'openvpn', 'nosuchservice' ]) {
			let c = ubus.stub({ uci: { network: { w: { '.type': 'interface', '.anonymous': false, ...wg, listen_port: v } } } });
			let r = interfaces.validate({ ...wg, listen_port: read(v), mtu: 1400 }, c, 'w', { mtu: 1400 });
			t.assert_deep_equal(field_codes(r, 'listen_port'), [], v);
			c = ubus.stub({ uci: { network: { w: { '.type': 'interface', '.anonymous': false, proto: 'static', listen_port: v } } } });
			t.assert_deep_equal(field_codes(interfaces.validate({ ...wg }, c, 'w', { ...wg }, true), 'listen_port'), [], v);
		}
		let c = ubus.stub({ uci: { network: { w: { '.type': 'interface', '.anonymous': false, proto: 'static', listen_port: '65536' } } } });
		t.assert_deep_equal(field_codes(interfaces.validate({ ...wg }, c, 'w', { ...wg }, true), 'listen_port'), [ 'conflict' ]);
	});
	t.it('refuses -1 on wireguard, and still answers only conflict for it on another proto', () => {
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...wg, listen_port: -1 }, null), 'listen_port'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(full_validate(interfaces, { ...wg, listen_port: 0 }, null), 'listen_port'), []);
		t.assert_deep_equal(field_codes(interfaces.validate({ proto: 'dhcp', listen_port: -1 }, null), 'listen_port'), [ 'conflict' ]);
	});
	t.it('lets a stored -1 through the PATCH that switches proto away from wireguard', () => {
		let merged = { ...wg, proto: 'dhcp', listen_port: -1 };
		t.assert_deep_equal(field_codes(interfaces.validate(merged, null, 'w', { proto: 'dhcp' }), 'listen_port'), []);
	});
	t.it('refuses a stored -1 in a PATCH that leaves it', () => {
		let merged = { ...wg, listen_port: -1 };
		t.assert_deep_equal(field_codes(interfaces.validate(merged, null, 'w', { mtu: 1400 }), 'listen_port'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(interfaces.validate({ ...merged, disabled: true }, null, 'w', { disabled: true }), 'listen_port'), [ 'out_of_range' ]);
		t.assert_deep_equal(field_codes(interfaces.validate(merged, null, 'w', merged), 'listen_port'), [ 'out_of_range' ]);
	});
});

// instance carries x-uapi-clear-on-omit on the three, so the Terraform provider leaves a removed
// attribute out of its PUT, and that has to give the record to every dnsmasq instance again.
t.describe('dhcp hosts, domains and cnames instance', () => {
	let cases = [
		[ 'dhcp.hosts', 'host', { mac: [ '02:00:00:00:00:01' ], ip: '192.168.1.50', name: 'nas' },
		  { macs: [ '02:00:00:00:00:01' ], ip: '192.168.1.50', name: 'nas' }, { name: 'nas2' } ],
		[ 'dhcp.domains', 'domain', { name: 'nas', ip: '192.168.1.10' },
		  { name: 'nas', ip: '192.168.1.10' }, { ip: '192.168.1.11' } ],
		[ 'dhcp.cnames', 'cname', { cname: 'www.lan', target: 'nas.lan' },
		  { cname: 'www.lan', target: 'nas.lan' }, { target: 'nas2.lan' } ],
	];
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let ctx = { request_id: "01hx0000000000000000000000" };

	t.it('a PUT that leaves it out removes it, a PATCH that leaves it out keeps it, and a null removes it', () => {
		for (let c in cases) {
			let mod = loadfile('src/resources/' + c[0] + '.uc')();
			t.assert_equal(mod.schema_properties.instance['x-uapi-clear-on-omit'], true, c[0]);
			let h = handler.make(mod, { tx });
			let rec = { '.type': c[1], '.anonymous': false, instance: 'main' };
			for (let k, v in c[2]) rec[k] = v;
			let conn = ubus.stub({ uci: { dhcp: { main: { '.type': 'dnsmasq', '.anonymous': false }, rec } } });
			t.assert_equal(h.patch(conn, ctx, 'rec', c[4]).status, 200, c[0]);
			t.assert_equal(conn._state.uci.dhcp.rec.instance, 'main', c[0]);
			t.assert_equal(h.replace(conn, ctx, 'rec', c[3]).status, 200, c[0]);
			t.assert_equal(conn._state.uci.dhcp.rec.instance, null, c[0]);
			t.assert_equal(h.get_one(conn, ctx, 'rec').body.instance, null, c[0]);
			t.assert_equal(h.patch(conn, ctx, 'rec', { instance: 'main' }).status, 200, c[0]);
			t.assert_equal(conn._state.uci.dhcp.rec.instance, 'main', c[0]);
			t.assert_equal(h.patch(conn, ctx, 'rec', { instance: null }).status, 200, c[0]);
			t.assert_equal(conn._state.uci.dhcp.rec.instance, null, c[0]);
		}
	});

	t.it('a stored list reads as its values joined with spaces, as dnsmasq.init reads it', () => {
		for (let c in cases) {
			let rec = { '.type': c[1], '.anonymous': false, instance: [ 'main', 'guest' ] };
			for (let k, v in c[2]) rec[k] = v;
			t.assert_equal(loadfile('src/resources/' + c[0] + '.uc')().fromUci(rec).instance, 'main guest', c[0]);
		}
	});
});
