let t = require('harness');
let ubus = require('bus');
let handler = require('handler');

let ctx = { request_id: "01hx0000000000000000000000" };
let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
const SECTIONS = {
	zones:     { '.type': 'zone', name: 'wan' },
	rules:     { '.type': 'rule', name: 'r', target: 'ACCEPT', src: 'lan' },
	redirects: { '.type': 'redirect', name: 'r', src: 'lan' },
	nat:       { '.type': 'nat', name: 'r', target: 'ACCEPT' },
};

function each(names, fn) {
	for (let name in names) {
		let h = handler.make(loadfile(sprintf('src/resources/firewall.%s.uc', name))(), { tx });
		let box = (s) => ubus.stub({ uci: { firewall: {
			z: { '.type': 'zone', '.anonymous': false, name: 'lan' },
			s: { '.anonymous': false, ...SECTIONS[name], ...s },
		} } });
		fn(h, box, name);
	}
}

const LOGGING = [ "rules", "redirects", "nat" ];
const LIMITED = [ "zones", "rules", "redirects" ];
let stored = (c, opt) => c._state.uci.firewall.s[opt];
let codes = (r) => map(r.body.errors ?? [], (e) => [ e.field, e.code ]);
let swept = (h, c) => map(filter(h.sweep(c), (f) => f.id == 's')[0]?.errors ?? [], (e) => [ e.field, e.code, e.live ]);

function chars(n) {
	let s = "";
	for (let i = 0; i < n; i++) s += "a";
	return s;
}

t.describe('firewall log', () => {
	t.it('reads each stored spelling as it is, and an unset one as null', () => {
		each(LOGGING, (h, box, name) => {
			t.assert_equal(h.get_one(box({}), ctx, 's').body.log, null, name);
			for (let v in [ '1', 'yes', '0', 'off', 'my prefix: ' ])
				t.assert_equal(h.get_one(box({ log: v }), ctx, 's').body.log, v, name);
		});
	});

	t.it('a PUT of the read keeps it, a PUT without it and a null PATCH remove it', () => {
		each(LOGGING, (h, box, name) => {
			let c = box({ log: 'in: ' });
			let read = h.get_one(c, ctx, 's').body;
			delete read.runtime;
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name);
			t.assert_equal(stored(c, 'log'), 'in: ', name);
			delete read.log;
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name);
			t.assert_equal(stored(c, 'log'), null, name);
			t.assert_equal(h.patch(c, ctx, 's', { log: '1' }).status, 200, name);
			t.assert_equal(stored(c, 'log'), '1', name);
			t.assert_equal(h.patch(c, ctx, 's', { log: null }).status, 200, name);
			t.assert_equal(stored(c, 'log'), null, name);
		});
	});

	t.it('refuses a prefix for which nft loads no ruleset', () => {
		each(LOGGING, (h, box, name) => {
			t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { log: 'a$ b' })), [ [ "log", "invalid_format" ] ], name);
			t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { log: chars(128) })), [ [ "log", "out_of_range" ] ], name);
			for (let v in [ chars(127), 'costs $5: ', 'say "hi": ' ])
				t.assert_equal(h.patch(box({}), ctx, 's', { log: v }).status, 200, name);
		});
	});

	t.it('refuses a name with a variable only while log makes the prefix of it', () => {
		each(LOGGING, (h, box, name) => {
			t.assert_deep_equal(codes(h.patch(box({ name: 'a$b' }), ctx, 's', { log: '1' })), [ [ "name", "conflict" ] ], name);
			t.assert_deep_equal(codes(h.patch(box({ log: 'on' }), ctx, 's', { name: 'a$b' })), [ [ "name", "conflict" ] ], name);
			for (let v in [ '0', 'in: ' ])
				t.assert_equal(h.patch(box({ name: 'a$b' }), ctx, 's', { log: v }).status, 200, name);
			t.assert_equal(h.patch(box({ name: 'costs $5' }), ctx, 's', { log: '1' }).status, 200, name);
		});
	});

	t.it('a stored prefix that nft refuses blocks the writes of an enabled section only', () => {
		each(LOGGING, (h, box, name) => {
			t.assert_equal(h.patch(box({ log: 'a$' }), ctx, 's', { name: 'x' }).status, 422, name);
			t.assert_equal(h.patch(box({ log: 'a$', enabled: '0' }), ctx, 's', { name: 'x' }).status, 200, name);
			t.assert_equal(h.patch(box({ log: 'a$', enabled: '0' }), ctx, 's', { enabled: true }).status, 422, name);
			t.assert_equal(h.patch(box({ enabled: '0' }), ctx, 's', { log: 'a$' }).status, 422, name);
		});
	});

	t.it('a stored list reads null and is a live error, and a write replaces it', () => {
		each(LOGGING, (h, box, name) => {
			let c = box({ log: [ '1' ] });
			t.assert_equal(h.get_one(c, ctx, 's').body.log, null, name);
			t.assert_deep_equal(swept(h, c), [ [ "log", "invalid_format", true ] ], name);
			t.assert_equal(h.patch(c, ctx, 's', { name: 'x' }).status, 422, name);
			t.assert_equal(h.patch(c, ctx, 's', { log: null }).status, 200, name);
			t.assert_equal(stored(c, 'log'), null, name);
		});
	});
});

t.describe('firewall log_limit', () => {
	t.it('round-trips, and a PUT without it and a null PATCH remove it', () => {
		each(LIMITED, (h, box, name) => {
			t.assert_equal(h.get_one(box({}), ctx, 's').body.log_limit, null, name);
			let c = box({ log_limit: '10/m' });
			let read = h.get_one(c, ctx, 's').body;
			t.assert_equal(read.log_limit, '10/m', name);
			delete read.runtime;
			t.assert_equal(h.replace(c, ctx, 's', { ...read, log_limit: '5' }).status, 200, name);
			t.assert_equal(stored(c, 'log_limit'), '5', name);
			t.assert_equal(h.patch(c, ctx, 's', { log_limit: null }).status, 200, name);
			t.assert_equal(stored(c, 'log_limit'), null, name);
			delete read.log_limit;
			c = box({ log_limit: '10/m' });
			t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name);
			t.assert_equal(stored(c, 'log_limit'), null, name);
		});
	});

	t.it('refuses a limit that fw4 or nft refuses, stored or sent', () => {
		each(LIMITED, (h, box, name) => {
			for (let v in [ 'abc', '5/fortnight', '5/Minute', '-5', '5/' ]) {
				t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { log_limit: v })), [ [ "log_limit", "invalid_format" ] ], name);
				t.assert_equal(length(swept(h, box({ log_limit: v }))), 1, name);
			}
			for (let v in [ '0', '0/day', '18446744073709551611' ])
				t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { log_limit: v })), [ [ "log_limit", "out_of_range" ] ], name);
		});
	});

	t.it('a stored rate that nft refuses counts only where fw4 renders it', () => {
		each([ "rules", "redirects" ], (h, box, name) => {
			t.assert_equal(h.patch(box({ log_limit: '0' }), ctx, 's', { name: 'x' }).status, 200, name);
			t.assert_equal(h.patch(box({ log_limit: '0', log: '1' }), ctx, 's', { name: 'x' }).status, 422, name);
		});
		each([ "zones" ], (h, box) => t.assert_equal(h.patch(box({ log_limit: '0' }), ctx, 's', { mtu_fix: true }).status, 422));
	});

	t.it('a stored list reads null and is a live error', () => {
		each(LIMITED, (h, box, name) => {
			let c = box({ log_limit: [ '5' ] });
			t.assert_equal(h.get_one(c, ctx, 's').body.log_limit, null, name);
			t.assert_deep_equal(swept(h, c), [ [ "log_limit", "invalid_format", true ] ], name);
		});
	});
});

t.describe('firewall.zones log', () => {
	t.it('reads the number that fw4 parses, and 0 when unset', () => {
		each([ "zones" ], (h, box) => {
			for (let v in [ [ null, 0 ], [ '1', 1 ], [ '3', 3 ], [ '0x2', 2 ], [ '1.5', 1 ] ])
				t.assert_equal(h.get_one(box({ log: v[0] }), ctx, 's').body.log, v[1]);
		});
	});

	t.it('writes, clears and drops it, and refuses a negative number', () => {
		each([ "zones" ], (h, box) => {
			let c = box({});
			t.assert_equal(h.patch(c, ctx, 's', { log: 3 }).status, 200);
			t.assert_equal(stored(c, 'log'), '3');
			t.assert_equal(h.patch(c, ctx, 's', { log: null }).status, 200);
			t.assert_equal(stored(c, 'log'), null);
			c = box({ log: '1' });
			t.assert_equal(h.replace(c, ctx, 's', { name: 'wan' }).status, 200);
			t.assert_equal(stored(c, 'log'), null);
			t.assert_deep_equal(codes(h.patch(c, ctx, 's', { log: -1 })), [ [ "log", "out_of_range" ] ]);
		});
	});

	t.it('a value for which fw4 skips the zone reads null and is a live error', () => {
		each([ "zones" ], (h, box) => {
			for (let v in [ 'true', [ '1' ] ]) {
				let c = box({ log: v });
				t.assert_equal(h.get_one(c, ctx, 's').body.log, null);
				t.assert_deep_equal(swept(h, c), [ [ "log", "invalid_format", true ] ]);
				t.assert_equal(h.patch(c, ctx, 's', { log: 1 }).status, 200);
				t.assert_equal(stored(c, 'log'), '1');
			}
		});
	});
});
