let t = require('harness');
let ubus = require('bus');
let handler = require('handler');

let ctx = { request_id: "01hx0000000000000000000000" };
let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };

// The rules of /etc/config/firewall of firewall4 0aaebe8.
const STOCK_RULES = [
	{ name: 'Allow-DHCP-Renew', src: 'wan', proto: 'udp', dest_port: '68', target: 'ACCEPT',
	  family: 'ipv4' },
	{ name: 'Allow-Ping', src: 'wan', proto: 'icmp', icmp_type: 'echo-request', family: 'ipv4',
	  target: 'ACCEPT' },
	{ name: 'Allow-IGMP', src: 'wan', proto: 'igmp', dest_ip: '224.0.0.0/4', family: 'ipv4',
	  target: 'ACCEPT' },
	{ name: 'Allow-DHCPv6', src: 'wan', proto: 'udp', dest_ip: 'fe80::/10', dest_port: '546',
	  family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Allow-MLD', src: 'wan', proto: 'icmp', src_ip: 'fe80::/10',
	  icmp_type: [ '130/0', '131/0', '132/0', '143/0' ], family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Allow-ICMPv6-Input', src: 'wan', proto: 'icmp',
	  icmp_type: [ 'echo-request', 'destination-unreachable', 'packet-too-big', 'time-exceeded', 'bad-header', 'unknown-header-type' ],
	  limit: '1000/sec', family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Drop-ICMPv6-Ping-Input', src: 'wan', proto: 'icmp', icmp_type: [ 'echo-request' ],
	  family: 'ipv6', target: 'DROP' },
	{ name: 'Allow-ICMPv6-ND', src: 'wan', proto: 'icmp',
	  icmp_type: [ 'router-solicitation', 'neighbour-solicitation', 'neighbour-advertisement' ],
	  family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Allow-ICMPv6-RA', src: 'wan', proto: 'icmp', src_ip: 'fe80::/10',
	  icmp_type: [ 'router-advertisement' ], family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Allow-ICMPv6-Forward', src: 'wan', dest: '*', proto: 'icmp',
	  icmp_type: [ 'echo-request' ], limit: '1000/sec', family: 'ipv6', target: 'ACCEPT' },
	{ name: 'Drop-ICMPv6-Ping-Forward', src: 'wan', dest: '*', proto: 'icmp',
	  icmp_type: [ 'echo-request' ], family: 'ipv6', target: 'DROP' },
	{ name: 'Allow-IPSec-ESP', src: 'wan', dest: 'lan', proto: 'esp', family: 'ipv6',
	  target: 'ACCEPT' },
	{ name: 'Allow-ISAKMP', src: 'wan', dest: 'lan', dest_port: '500', proto: 'udp', family: 'ipv6',
	  target: 'ACCEPT' },
];

const SECTIONS = {
	rules:     { '.type': 'rule', name: 'r', target: 'ACCEPT', src: 'lan' },
	redirects: { '.type': 'redirect', name: 'r', src: 'lan' },
	nat:       { '.type': 'nat', name: 'r', target: 'ACCEPT' },
};

function each(fn) {
	for (let name in SECTIONS) {
		let h = handler.make(loadfile(sprintf('src/resources/firewall.%s.uc', name))(), { tx });
		let box = (s) => ubus.stub({ uci: { firewall: {
			z: { '.type': 'zone', '.anonymous': false, name: 'lan' },
			s: { '.anonymous': false, ...SECTIONS[name], ...s },
		} } });
		fn(h, box, name);
	}
}

let stored = (c) => c._state.uci.firewall.s;
let codes = (r) => map(r.body.errors ?? [], (e) => [ e.field, e.code ]);
let swept = (h, c) => map(filter(h.sweep(c), (f) => f.id == 's')[0]?.errors ?? [], (e) => [ e.field, e.code, e.live ]);

t.describe('firewall.rules, the stock config', () => {
	t.it('a PUT of the read of each rule keeps every option', () => {
		let h = handler.make(loadfile('src/resources/firewall.rules.uc')(), { tx });
		let lists = (s) => {
			let out = {};
			for (let k in sort(keys(s))) if (substr(k, 0, 1) != '.') out[k] = type(s[k]) == "array" ? s[k] : [ s[k] ];
			return out;
		};
		for (let rule in STOCK_RULES) {
			let c = ubus.stub({ uci: { firewall: {
				lan: { '.type': 'zone', '.anonymous': false, name: 'lan' },
				wan: { '.type': 'zone', '.anonymous': false, name: 'wan' },
				s: { '.type': 'rule', '.anonymous': false, ...rule },
			} } });
			let read = h.get_one(c, ctx, 's').body;
			delete read.runtime;
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, rule.name);
			let kept = lists(stored(c));
			delete kept.enabled;
			t.assert_deep_equal(kept, lists(rule), rule.name);
		}
	});
});

t.describe('firewall limit and limit_burst', () => {
	t.it('reads the stored rate as it is and the burst as fw4 parses it, and unset ones as null', () => {
		each((h, box, name) => {
			let read = (s) => { let b = h.get_one(box(s), ctx, 's').body; return [ b.limit, b.limit_burst ]; };
			t.assert_deep_equal(read({}), [ null, null ], name);
			t.assert_deep_equal(read({ limit: '!10/sec', limit_burst: '0x10' }), [ '!10/sec', 16 ], name);
		});
	});

	t.it('a PUT of the read keeps them, a PUT without them and a null PATCH remove them', () => {
		each((h, box, name) => {
			let c = box({ limit: '1000/sec', limit_burst: '20' });
			let read = h.get_one(c, ctx, 's').body;
			delete read.runtime;
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name);
			t.assert_deep_equal([ stored(c).limit, stored(c).limit_burst ], [ '1000/sec', '20' ], name);
			delete read.limit;
			delete read.limit_burst;
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name);
			t.assert_deep_equal([ stored(c).limit, stored(c).limit_burst ], [ null, null ], name);
			t.assert_equal(h.patch(c, ctx, 's', { limit: '5', limit_burst: 7 }).status, 200, name);
			t.assert_deep_equal([ stored(c).limit, stored(c).limit_burst ], [ '5', '7' ], name);
			t.assert_equal(h.patch(c, ctx, 's', { limit: null, limit_burst: null }).status, 200, name);
			t.assert_deep_equal([ stored(c).limit, stored(c).limit_burst ], [ null, null ], name);
		});
	});

	t.it('refuses what fw4 or nft refuses', () => {
		each((h, box, name) => {
			let send = (body) => codes(h.patch(box({}), ctx, 's', body));
			for (let v in [ 'abc', '5/fortnight', '5/Minute', '-5', '5/' ]) {
				t.assert_deep_equal(send({ limit: v }), [ [ "limit", "invalid_format" ] ], name);
				t.assert_equal(length(swept(h, box({ limit: v }))), 1, name);
			}
			for (let v in [ '0', '!0/day', '18446744073709551611' ])
				t.assert_deep_equal(send({ limit: v }), [ [ "limit", "out_of_range" ] ], name);
			t.assert_match(h.patch(box({}), ctx, 's', { limit: '0' }).body.errors[0].message, /rate of 0/, name);
			t.assert_deep_equal(send({ limit: '1/minute', limit_burst: 4294967295 }), [ [ "limit", "out_of_range" ] ], name);
			t.assert_deep_equal(send({ limit_burst: -1 }), [ [ "limit_burst", "out_of_range" ] ], name);
		});
	});

	t.it('a stored value that only nft refuses counts where fw4 renders it', () => {
		each((h, box, name) => {
			let patch = (s) => codes(h.patch(box(s), ctx, 's', { name: 'x' }));
			t.assert_deep_equal(patch({ limit: '0' }), [ [ "limit", "out_of_range" ] ], name);
			t.assert_deep_equal(patch({ limit: '0', enabled: '0' }), [], name);
			t.assert_deep_equal(codes(h.patch(box({ enabled: '0' }), ctx, 's', { limit: '0' })), [ [ "limit", "out_of_range" ] ], name);
			for (let v in [ '16.5', '-1' ]) {
				t.assert_equal(patch({ limit: '5', limit_burst: v })[0][0], "limit_burst", name);
				t.assert_deep_equal(patch({ limit_burst: v }), [], name);
				t.assert_deep_equal(patch({ limit: '5', limit_burst: v, enabled: '0' }), [], name);
			}
		});
	});

	t.it('a value for which fw4 skips the section reads null and is a live error', () => {
		each((h, box, name) => {
			let c = box({ limit: [ '5' ] });
			t.assert_equal(h.get_one(c, ctx, 's').body.limit, null, name);
			t.assert_deep_equal(swept(h, c), [ [ "limit", "invalid_format", true ] ], name);
			t.assert_equal(h.patch(c, ctx, 's', { limit: null }).status, 200, name);
			t.assert_equal(stored(c).limit, null, name);
			for (let v in [ 'abc', [ '5' ] ]) {
				c = box({ limit_burst: v });
				t.assert_equal(h.get_one(c, ctx, 's').body.limit_burst, null, name);
				t.assert_deep_equal(swept(h, c), [ [ "limit_burst", "invalid_format", true ] ], name);
				t.assert_equal(h.patch(c, ctx, 's', { limit_burst: null }).status, 200, name);
				t.assert_equal(stored(c).limit_burst, null, name);
			}
		});
	});
});
