let t = require('harness');
let ubus = require('bus');
let handler = require('handler');

let ctx = { request_id: "01hx0000000000000000000000" };
let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
let load = (name) => handler.make(loadfile(sprintf('src/resources/firewall.%s.uc', name))(), { tx });
let codes = (r) => map(r.body.errors ?? [], (e) => [ e.field, e.code ]);
let swept = (h, c) => map(filter(h.sweep(c), (f) => f.id == 's')[0]?.errors ?? [], (e) => [ e.field, e.code, e.live ]);
let stored = (c) => c._state.uci.firewall.s;

function chars(n) {
	let s = "";
	for (let i = 0; i < n; i++) s += "a";
	return s;
}

const FULL = { name: 'blocked', comment: 'c', enabled: '1', family: 'ipv4', match: [ 'src_net', 'dest_port' ],
               entry: [ '10.0.0.0/8 80' ], maxelem: '10', timeout: '60', counters: '1', loadfile: '/etc/luci-uploads/x' };
const READ = { ...FULL, enabled: true, maxelem: 10, timeout: 60, counters: true };

t.describe('firewall.ipsets', () => {
	let h = load('ipsets');
	let box = (s) => ubus.stub({ uci: { firewall: {
		s: { '.type': 'ipset', '.anonymous': false, name: 'blocked', match: [ 'ip' ], ...s },
		other: { '.type': 'ipset', '.anonymous': false, name: 'other', match: [ 'mac' ] },
	} } });
	let patch = (s, body) => h.patch(box(s), ctx, 's', body);

	t.it('reads each option, and the defaults when unset', () => {
		let set = h.get_one(box(FULL), ctx, 's').body, unset = h.get_one(box({}), ctx, 's').body;
		for (let f, v in READ) t.assert_deep_equal(set[f], v, f);
		t.assert_equal(unset.enabled, true);
		t.assert_equal(unset.counters, false);
		for (let f in [ 'comment', 'family', 'entry', 'maxelem', 'timeout', 'loadfile' ])
			t.assert_equal(unset[f], null, f);
	});

	t.it('creates what the body says, and a null PATCH and a PUT without a field remove it', () => {
		let c = box({});
		let made = h.create(c, ctx, { ...READ, id: 'new', name: 'fresh' });
		t.assert_equal(made.status, 200);
		for (let f, v in FULL) t.assert_deep_equal(c._state.uci.firewall.new[f], f == 'name' ? 'fresh' : v, f);
		for (let f in FULL) {
			if (f == 'name' || f == 'match') continue;
			c = box(FULL);
			t.assert_equal(h.patch(c, ctx, 's', { [f]: null }).status, 200, f);
			t.assert_equal(stored(c)[f], null, f);
			c = box(FULL);
			let body = { ...READ };
			delete body[f];
			t.assert_equal(h.replace(c, ctx, 's', body).status, 200, f);
			t.assert_equal(stored(c)[f], null, f);
		}
	});

	t.it('requires a name and a field to match', () => {
		t.assert_deep_equal(codes(h.create(box({}), ctx, { match: [ 'ip' ] })), [ [ "name", "required" ] ]);
		for (let v in [ null, [] ])
			t.assert_deep_equal(codes(h.create(box({}), ctx, { name: 'x', match: v })), [ [ "match", "required" ] ]);
	});

	t.it('refuses a name for which fw4 skips the set or nft loads no ruleset, and one in use', () => {
		for (let v in [ '1a', 'a b', 'set', 'ip', 'xt', 'accept', '.', 'll', chars(256) ])
			t.assert_deep_equal(codes(patch({}, { name: v })), [ [ "name", "invalid_format" ] ], v);
		for (let v in [ 'Set', 'a.b/c-d', '.x', chars(255) ]) t.assert_equal(patch({}, { name: v }).status, 200, v);
		t.assert_deep_equal(codes(patch({}, { name: 'other' })), [ [ "name", "conflict" ] ]);
		t.assert_equal(patch({ name: 'set' }, { comment: 'x' }).status, 200);
	});

	t.it('refuses a comment past the limit of nft, and a stored one only on an enabled set', () => {
		t.assert_deep_equal(codes(patch({}, { comment: chars(129) })), [ [ "comment", "out_of_range" ] ]);
		t.assert_equal(patch({}, { comment: chars(128) }).status, 200);
		t.assert_equal(patch({ comment: chars(129) }, { counters: true }).status, 422);
		t.assert_equal(patch({ comment: chars(129), enabled: '0' }, { counters: true }).status, 200);
		t.assert_equal(patch({ enabled: '0' }, { comment: chars(129) }).status, 422);
	});

	t.it('reads the spellings of a field that fw4 takes', () => {
		let read = (v) => h.get_one(box({ match: v }), ctx, 's').body.match;
		t.assert_deep_equal(read('src_ip dst_PORT'), [ 'src_ip', 'dst_port' ]);
		t.assert_deep_equal(read([ 'N', 'dest_m' ]), [ 'net', 'dest_mac' ]);
		t.assert_deep_equal(codes(patch({}, { match: [ 'src_set' ] })), [ [ "match[0]", "not_in_enum" ] ]);
	});

	t.it('refuses the family any with an ip or a net', () => {
		for (let v in [ 'ip', 'dest_net' ])
			t.assert_deep_equal(codes(patch({ match: [ v ] }, { family: 'any' })), [ [ "family", "conflict" ] ], v);
		for (let v in [ 'mac', 'port' ]) t.assert_equal(patch({ match: [ v ] }, { family: 'any' }).status, 200, v);
	});

	t.it('refuses an entry that fw4 leaves out of the set or that breaks the ruleset', () => {
		const CASES = {
			ip: { good: [ '192.0.2.1', '192.0.2.0/24', '192.0.2.1-192.0.2.9', 'lan' ],
			      bad: [ 'fd00::1', 'fd00::1-fd00::9', '192.0.2.1 80', '!192.0.2.1', '192.0.2.300', '192.0.2.9-192.0.2.1', '' ] },
			net: { good: [ '192.0.2.0/24', '192.0.2.1', '192.0.2.0/255.255.255.0', '192.0.2.1-192.0.2.9', 'lan' ], bad: [ 'fd00::/8', '192.0.2.0/33', '192.0.2.0/255.0.255.0' ] },
			port: { good: [ '443' ], bad: [ '80-90', '80:90', '!80', '65536', 'http' ] },
			mac: { good: [ '02:00:00:AA:bb:01', '2-0-0-aa-bb-1', '02:00:00:00:00:0a-02:00:00:00:01:00' ],
			       bad: [ '02:00:00:aa:bb', '192.0.2.1', '02:00:00:00:00:02-02:00:00:00:00:01', '02:00:00:00:00:01-' ] },
		};
		for (let f, c in CASES) {
			for (let v in c.good) t.assert_equal(patch({ match: [ f ] }, { entry: [ v ] }).status, 200, f + " " + v);
			for (let v in c.bad)
				t.assert_deep_equal(codes(patch({ match: [ f ] }, { entry: [ c.good[0], v ] })), [ [ "entry[1]", "invalid_format" ] ], f + " " + v);
		}
		t.assert_equal(patch({ match: [ 'net' ], family: 'ipv6' }, { entry: [ 'fd00::/8' ] }).status, 200);
		t.assert_equal(patch({ match: [ 'net' ], family: 'ipv6' }, { entry: [ '192.0.2.0/24' ] }).status, 422);
		t.assert_equal(patch({ match: [ 'ip', 'port' ] }, { entry: [ '192.0.2.1 80' ] }).status, 200);
		t.assert_equal(patch({ match: [ 'ip', 'port' ] }, { entry: [ '80 192.0.2.1' ] }).status, 422);
	});

	t.it('a stored entry that fw4 leaves out blocks no write, until the fields or the family change', () => {
		let s = { entry: [ 'fd00::1' ] };
		t.assert_deep_equal(swept(h, box(s)), []);
		t.assert_equal(patch(s, { entry: [ 'fd00::1', '192.0.2.1' ] }).status, 200);
		t.assert_equal(patch(s, { match: [ 'mac' ] }).status, 422);
		t.assert_equal(patch(s, { family: 'ipv6' }).status, 200);
		t.assert_equal(patch({ family: 'ipv6', ...s }, { family: 'ipv4' }).status, 422);
	});

	t.it('refuses more entries than maxelem', () => {
		let two = { entry: [ '192.0.2.1', '192.0.2.2', '192.0.2.2' ] };
		t.assert_deep_equal(codes(patch(two, { maxelem: 1 })), [ [ "maxelem", "conflict" ] ]);
		for (let v in [ 0, 2 ]) t.assert_equal(patch(two, { maxelem: v }).status, 200);
		t.assert_equal(patch({ ...two, match: [ 'net' ] }, { maxelem: 1 }).status, 422);
		t.assert_equal(patch({ ...two, maxelem: '1' }, { comment: 'x' }).status, 422);
		t.assert_equal(patch({ ...two, maxelem: '1', enabled: '0' }, { comment: 'x' }).status, 200);
		t.assert_equal(patch({ entry: [ '192.0.2.1' ], maxelem: '1', enabled: '0' }, two).status, 422);
	});

	t.it('counts a prefix and a range as one element, and a stored set of them blocks no other write', () => {
		for (let s in [
			{ match: [ 'net' ], entry: [ '192.0.2.0/24', '198.51.100.0/24', '203.0.113.0/24' ] },
			{ match: [ 'ip' ], entry: [ '192.0.2.0/24', '198.51.100.1-198.51.100.9', '203.0.113.1' ] },
			{ match: [ 'net' ], family: 'ipv6', entry: [ 'fd00:1::/64', 'fd00:2::1-fd00:2::9', 'fd00:3::1' ] },
			{ match: [ 'net', 'port' ], entry: [ '192.0.2.0/24 80', '192.0.2.0/24 443', '198.51.100.1-198.51.100.9 80' ] },
			{ match: [ 'mac' ], entry: [ '02:00:00:00:00:01-02:00:00:00:00:09', '02:00:00:00:01:01', '02:00:00:00:02:01' ] },
		]) {
			let label = sprintf("%J", s), conflict = [ [ "maxelem", "conflict" ] ];
			t.assert_deep_equal(codes(patch(s, { maxelem: 2 })), conflict, label);
			for (let v in [ 0, 3, 4 ]) t.assert_equal(patch(s, { maxelem: v }).status, 200, label);
			t.assert_deep_equal(codes(patch({ ...s, maxelem: '2', entry: [ s.entry[0] ] }, { entry: s.entry })), conflict, label);
			let over = { ...s, maxelem: '2' };
			t.assert_deep_equal(swept(h, box(over)), [], label);
			t.assert_equal(patch(over, { comment: 'x' }).status, 200, label);
			t.assert_equal(patch({ ...over, enabled: '0' }, { comment: 'x' }).status, 200, label);
			t.assert_deep_equal(codes(patch({ ...over, enabled: '0' }, { enabled: true })), conflict, label);
		}
	});

	t.it('a stored set over maxelem blocks a write when nft cannot merge its entries', () => {
		let status = (match, entry) => patch({ match: [ match ], entry, maxelem: '1' }, { comment: 'x' }).status;
		t.assert_equal(status('net', [ '192.0.2.2', '192.0.2.3' ]), 200);
		t.assert_equal(status('ip', [ '192.0.2.2', '192.0.2.3' ]), 422);
		t.assert_equal(status('mac', [ '02-00-00-00-00-01', '02-00-00-00-00-02' ]), 422);
		t.assert_equal(status('mac', [ '02:00:00:00:00:01-02:00:00:00:00:02', '02:00:00:00:00:03' ]), 200);
	});

	t.it('refuses a timeout, a maxelem and a loadfile out of bounds', () => {
		for (let v in [ { timeout: -1 }, { timeout: 4294968 }, { maxelem: -1 }, { maxelem: 4294967296 } ])
			t.assert_deep_equal(codes(patch({}, v)), [ [ keys(v)[0], "out_of_range" ] ]);
		t.assert_equal(patch({}, { maxelem: 4294967295 }).status, 200);
		t.assert_deep_equal(codes(patch({}, { loadfile: 'list.txt' })), [ [ "loadfile", "invalid_format" ] ]);
		t.assert_equal(patch({ loadfile: 'list.txt' }, { comment: 'x' }).status, 200);
	});

	t.it('a value that fw4 refuses reads null and is a live error, and a write replaces it', () => {
		for (let bad in [ { comment: [ 'c' ] }, { loadfile: [ '/x' ] }, { maxelem: 'abc' }, { timeout: [ '1' ] },
		                  { family: 'foo' }, { match: [ 'ip', 'set' ] }, { match: 'foo' } ]) {
			let f = keys(bad)[0], label = sprintf("%J", bad), c = box(bad);
			t.assert_equal(h.get_one(c, ctx, 's').body[f], null, label);
			t.assert_deep_equal(swept(h, c), [ [ f, "invalid_format", true ] ], label);
			t.assert_equal(h.patch(c, ctx, 's', { counters: true }).status, 422, label);
			t.assert_equal(h.patch(c, ctx, 's', { [f]: READ[f] }).status, 200, label);
		}
	});
});

t.describe('firewall match.ipset', () => {
	const SECTIONS = {
		rules:     { '.type': 'rule', target: 'ACCEPT', src: 'lan' },
		redirects: { '.type': 'redirect', src: 'lan' },
	};
	let set = (s) => ({ '.type': 'ipset', '.anonymous': false, ...s });
	let each = (fn) => {
		for (let name, section in SECTIONS) {
			let h = load(name);
			let box = (s, ubus_responses) => ubus.stub({ ubus: ubus_responses, uci: { firewall: {
				z: { '.type': 'zone', '.anonymous': false, name: 'lan' },
				a: set({ name: 'addrs', match: [ 'src_ip' ] }),
				p: set({ name: 'ports', match: [ 'ip', 'dest_port' ], family: 'ipv6' }),
				m: set({ name: 'macs', match: [ 'mac' ], family: 'any' }),
				u: set({ name: 'anymacs', match: [ 'mac' ] }),
				v6: set({ name: 'six', match: [ 'net' ], family: 'ipv6' }),
				ap: set({ name: 'anyports', match: [ 'port' ], family: 'any' }),
				d: set({ name: 'dmacs', match: [ 'dest_mac' ] }),
				off: set({ name: 'off', match: [ 'ip' ], enabled: '0' }),
				b1: set({ name: 'nomatch' }),
				b2: set({ name: 'typeset', match: [ 'ip', 'set' ] }),
				b3: set({ name: 'anyip', match: [ 'ip' ], family: 'any' }),
				b4: set({ name: 'badfamily', match: [ 'ip' ], family: 'foo' }),
				s: { '.anonymous': false, ...section, ...s },
			} } });
			fn(h, box, name, (match) => codes(h.patch(box({}), ctx, 's', { match })));
		}
	};

	t.it('reads an option and a list, and stores one set as an option', () => {
		each((h, box, name) => {
			let read = (v) => h.get_one(box({ ipset: v }), ctx, 's').body.match.ipset;
			t.assert_equal(read(null), null, name);
			t.assert_deep_equal(read('! addrs dest'), [ '! addrs dest' ], name);
			t.assert_deep_equal(read([ 'addrs', 'macs' ]), [ 'addrs', 'macs' ], name);
			let c = box({});
			t.assert_equal(h.patch(c, ctx, 's', { match: { ipset: [ '!addrs dest' ] } }).status, 200, name);
			t.assert_equal(stored(c).ipset, '!addrs dest', name);
			t.assert_equal(h.patch(c, ctx, 's', { match: { ipset: [ 'addrs', '!macs' ] } }).status, 200, name);
			t.assert_deep_equal(stored(c).ipset, [ 'addrs', '!macs' ], name);
			t.assert_equal(h.patch(c, ctx, 's', { match: { ipset: null } }).status, 200, name);
			t.assert_equal(stored(c).ipset, null, name);
			c = box({ ipset: 'addrs' });
			let body = h.get_one(c, ctx, 's').body;
			delete body.runtime;
			delete body.match.ipset;
			t.assert_equal(h.replace(c, ctx, 's', body).status, 200, name);
			t.assert_equal(stored(c).ipset, null, name);
		});
	});

	t.it('refuses a set that is missing, disabled or skipped by fw4 only when the write names it or enables the section', () => {
		each((h, box, name, sent) => {
			for (let v in [ 'nosuch', '!nosuch', 'off', 'nomatch', 'typeset', 'anyip', 'badfamily' ]) {
				t.assert_deep_equal(sent({ ipset: [ v ] }), [ [ "match.ipset[0]", "conflict" ] ], v);
				t.assert_deep_equal(swept(h, box({ ipset: v })), [], v);
				for (let body in [ { name: 'x' }, { enabled: false }, { match: { proto: [ 'udp' ], family: 'ipv4' } } ])
					t.assert_equal(h.patch(box({ ipset: v }), ctx, 's', body).status, 200, v);
				let c = box({ ipset: v }), read = h.get_one(c, ctx, 's').body;
				delete read.runtime;
				t.assert_equal(h.replace(c, ctx, 's', read).status, 200, v);
				t.assert_equal(h.patch(box({ ipset: v, enabled: '0' }), ctx, 's', { name: 'x' }).status, 200, v);
				t.assert_deep_equal(codes(h.patch(box({ ipset: v, enabled: '0' }), ctx, 's', { enabled: true })),
				                    [ [ "match.ipset[0]", "conflict" ] ], v);
			}
			t.assert_equal(h.patch(box({ enabled: '0' }), ctx, 's', { match: { ipset: [ 'off' ] } }).status, 200, name);
			t.assert_equal(h.patch(box({ enabled: '0' }), ctx, 's', { match: { ipset: [ 'nosuch' ] } }).status, 422, name);
			t.assert_equal(h.patch(box({ ipset: 'nosuch' }), ctx, 's', { match: { ipset: null } }).status, 200, name);
		});
	});

	t.it('takes a set that a service or an interface declares over ubus', () => {
		const REPLIES = {
			"service get_data": {
				banner: { firewall: [ { type: 'ipset', name: 'svc', match: 'src_net' }, { type: 'rule', name: 'notset' } ] },
				multi: { instance1: { firewall: [ { type: 'ipset', name: 'inst', match: [ 'ip' ], family: 'ipv6', enabled: true } ] } },
				gone: { firewall: [ { type: 'ipset', name: 'svcoff', match: [ 'ip' ], enabled: '0' }, { type: 'ipset', name: 'svcbad' } ] },
			},
			"network.interface dump": { interface: [ { interface: 'wan' },
				{ interface: 'vpn', data: { firewall: [ { type: 'ipset', name: 'iface', match: [ 'mac' ] }, { type: 'ipset', name: 'off', match: [ 'mac' ] } ] } } ] },
		};
		each((h, box, name) => {
			let sent = (match) => codes(h.patch(box({}, REPLIES), ctx, 's', { match }));
			for (let v in [ 'svc', 'inst', '!iface', 'off' ]) t.assert_deep_equal(sent({ ipset: [ v ] }), [], v);
			for (let v in [ 'notset', 'svcoff', 'svcbad', 'nosuch' ])
				t.assert_deep_equal(sent({ ipset: [ v ] }), [ [ "match.ipset[0]", "conflict" ] ], v);
			t.assert_deep_equal(sent({ ipset: [ 'inst' ], family: 'ipv4' }), [ [ "match.family", "conflict" ] ], name);
			t.assert_deep_equal(codes(h.patch(box({}, { "service get_data": { _error: "no procd" } }), ctx, 's', { match: { ipset: [ 'svc' ] } })),
			                    [ [ "match.ipset[0]", "conflict" ] ], name);
		});
	});

	t.it('refuses a form that fw4 cannot read', () => {
		each((h, box, name, sent) => {
			for (let v in [ '', '!', '1a', 'addrs foo', 'addrs src dest src dest' ])
				t.assert_deep_equal(sent({ ipset: [ v ] }), [ [ "match.ipset[0]", "invalid_format" ] ], v);
			for (let v in [ 'addrs src,dst', 'addrs  dest', '! addrs' ])
				t.assert_deep_equal(sent({ ipset: [ v ] }), [], v);
			for (let v in [ [ 'addrs', '!addrs' ], [ '!addrs dest', 'addrs dst' ], [ 'addrs', '!addrs src' ] ])
				t.assert_deep_equal(sent({ ipset: v }), [ [ "match.ipset[1]", "conflict" ] ], v[1]);
			for (let v in [ [ 'addrs', 'macs' ], [ 'addrs src', '!addrs dest' ], [ 'addrs', 'addrs' ] ])
				t.assert_deep_equal(sent({ ipset: v }), [], v[1]);
			t.assert_equal(h.patch(box({ ipset: 'addrs foo' }), ctx, 's', { name: 'x' }).status, 200, name);
		});
	});

	t.it('the family of a set decides which ICMP types a rule needs', () => {
		each((h, box, name, sent) => {
			if (name != 'rules') return;
			let v4 = [ 'timestamp-request' ], refused = [ [ "match.icmp_type", "conflict" ] ];
			t.assert_deep_equal(sent({ ipset: [ 'six' ], proto: [ 'icmp' ], icmp_type: v4 }), refused);
			t.assert_deep_equal(sent({ ipset: [ 'six' ], proto: [ 'icmp' ], icmp_type: [ 'packet-too-big' ] }), []);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], proto: [ 'icmp' ], dscp: 'CS1', icmp_type: v4 }), []);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], proto: [ 'icmp', 'icmpv6' ], icmp_type: v4 }), []);
			t.assert_deep_equal(sent({ ipset: [ 'macs' ], proto: [ 'icmp' ], dscp: 'CS1', icmp_type: v4 }), refused);
			t.assert_deep_equal(filter(sent({ ipset: [ 'anyports' ], proto: [ 'icmp', 'tcp' ], dscp: 'CS1', icmp_type: v4 }), (e) => e[0] == 'match.icmp_type'), []);
			let c = box({ proto: 'icmp', ipset: 'addrs', icmp_type: 'timestamp-request' });
			t.assert_deep_equal(h.sweep(c), []);
			c._state.uci.firewall.a.family = 'ipv6';
			t.assert_deep_equal(map(h.sweep(c)[0].errors, (e) => [ e.field, e.code, e.live ]), [ [ "match.icmp_type", "conflict", true ] ]);
			t.assert_equal(h.patch(c, ctx, 's', { name: 'other' }).status, 200);
			let declared = { "service get_data": { srv: { firewall: [ { type: 'ipset', name: 'addrs', match: [ 'ip' ], family: 'ipv6' } ] } } };
			t.assert_deep_equal(codes(h.patch(box({ proto: 'icmp' }, declared), ctx, 's', { match: { ipset: [ 'addrs' ], icmp_type: v4 } })), refused);
			c = box({ proto: 'icmp', icmp_type: 'timestamp-request' });
			t.assert_deep_equal(codes(h.patch(c, ctx, 's', { match: { ipset: [ 'six' ] } })), refused);
		});
	});

	t.it('refuses a set that fw4 cannot match with the protocol, the family or the direction', () => {
		each((h, box, name, sent) => {
			for (let p in [ [ 'icmp' ], [ 'all', 'icmp' ] ])
				t.assert_deep_equal(sent({ ipset: [ 'ports' ], proto: p }), [ [ "match.proto", "conflict" ] ], name);
			for (let p in [ null, [ 'tcp' ], [ 'all' ], [ 'TCP', 'icmp' ] ])
				t.assert_deep_equal(sent({ ipset: [ 'ports' ], proto: p }), [], name);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], proto: [ 'icmp' ] }), [], name);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], family: 'ipv6' }), [ [ "match.family", "conflict" ] ], name);
			t.assert_deep_equal(sent({ ipset: [ 'ports' ], family: 'ipv4' }), [ [ "match.family", "conflict" ] ], name);
			t.assert_deep_equal(sent({ ipset: [ 'addrs', 'macs', 'ports' ] }), [ [ "match.family", "conflict" ] ], name);
			for (let v in [ { ipset: [ 'macs' ], family: 'ipv6' }, { ipset: [ 'anymacs' ], family: 'ipv6' }, { ipset: [ 'addrs' ], family: 'ipv4' }, { ipset: [ 'dmacs src' ] } ])
				t.assert_deep_equal(sent(v), [], name);
			for (let v in [ 'macs dest', 'dmacs' ])
				t.assert_deep_equal(sent({ ipset: [ v ] }), [ [ "match.ipset[0]", "conflict" ] ], v);
			for (let p in [ 'icmpv6', 'ipv6-icmp', '58', 'ICMPv6' ]) {
				t.assert_deep_equal(sent({ ipset: [ 'addrs' ], proto: [ p ] }), [ [ "match.proto", "conflict" ] ], p);
				t.assert_deep_equal(sent({ ipset: [ 'addrs' ], proto: [ p, 'udp' ] }), [], p);
				t.assert_deep_equal(sent({ ipset: [ 'six' ], proto: [ p ], family: 'ipv4' }), [], p);
				t.assert_deep_equal(sent({ ipset: [ 'six' ], proto: [ p, 'tcp' ], family: 'ipv4' }), [], p);
			}
			t.assert_deep_equal(sent({ ipset: [ 'six' ], proto: [ 'icmp' ], family: 'ipv4' }), [ [ "match.family", "conflict" ] ], name);
			let c = box({ ipset: 'ports', proto: 'icmp' });
			t.assert_deep_equal(swept(h, c), [], name);
			t.assert_equal(h.patch(c, ctx, 's', { name: 'x' }).status, 200, name);
			t.assert_equal(h.patch(c, ctx, 's', { match: { proto: [ 'gre' ] } }).status, 422, name);
		});
	});

	t.it('refuses a set and addresses of the other family alone, when the write changes one of them', () => {
		each((h, box, name, sent) => {
			let val = (v) => (name == 'rules') ? [ v ] : v;
			for (let f in (name == 'rules' ? [ 'src_ip', 'dest_ip' ] : [ 'src_ip', 'src_dip', 'dest_ip' ])) {
				let bad = [ [ "match." + f, "conflict" ] ];
				t.assert_deep_equal(sent({ ipset: [ 'addrs' ], [f]: val('fd00::1') }), bad, f);
				t.assert_deep_equal(sent({ ipset: [ 'six' ], [f]: val('192.0.2.1') }), bad, f);
				t.assert_deep_equal(sent({ ipset: [ 'addrs' ], [f]: val('192.0.2.1') }), [], f);
				t.assert_deep_equal(sent({ ipset: [ 'macs' ], [f]: val('fd00::1') }), [], f);
				let c = box({ ipset: 'addrs', [f]: 'fd00::1' });
				t.assert_deep_equal(swept(h, c), [], f);
				t.assert_equal(h.patch(c, ctx, 's', { name: 'x' }).status, 200, f);
				t.assert_deep_equal(codes(h.patch(box({ ipset: 'addrs' }), ctx, 's', { match: { [f]: val('fd00::1') } })), bad, f);
			}
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], src_ip: val('!fd00::/8') }), [ [ "match.src_ip", "conflict" ] ], name);
			if (name != 'rules') return;
			t.assert_deep_equal(sent({ ipset: [ 'six' ], src_ip: [ '!192.0.2.0/24', '10.0.0.1-10.0.0.9' ] }), [ [ "match.src_ip", "conflict" ] ]);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], src_ip: [ 'fd00::1', '192.0.2.1' ] }), []);
			t.assert_deep_equal(sent({ ipset: [ 'addrs' ], src_ip: [ 'fd00::1', 'lan' ] }), []);
		});
	});
});
