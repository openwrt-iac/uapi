let t = require('harness');
let ubus = require('bus');
let handler = require('handler');
let cnames = loadfile('src/resources/dhcp.cnames.uc')();

let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
let h = handler.make(cnames, { tx });
let ctx = { request_id: "01hx0000000000000000000000" };

function box(extra) {
	let dhcp = {
		main:  { '.type': 'dnsmasq', '.anonymous': false },
		guest: { '.type': 'dnsmasq', '.anonymous': false },
	};
	for (let k, v in extra ?? {}) dhcp[k] = v;
	return ubus.stub({ uci: { dhcp } });
}
function fields(errs) { return map(errs, (e) => e.field + ":" + e.code); }

t.describe('dhcp.cnames contract', () => {
	t.it('reloads dnsmasq and unbound, which read cname sections, and not odhcpd', () => {
		t.assert_equal(cnames.package, "dhcp");
		t.assert_equal(cnames.type, "cname");
		t.assert_equal(cnames.reload, null);
		t.assert_deep_equal(cnames.reload_if_running, ["dnsmasq", "unbound"]);
	});
});

t.describe('dhcp.cnames read and write', () => {
	t.it('reads a LuCI section as unmanaged and an absent option as null', () => {
		let r = cnames.fromUci({ '.name': 'cfg0cf00b', '.anonymous': true, '.type': 'cname', cname: 'www.lan' });
		t.assert_false(r.managed);
		t.assert_equal(r.cname, 'www.lan');
		t.assert_equal(r.target, null);
		t.assert_equal(r.instance, null);
	});

	t.it('writes only the fields that the request holds', () => {
		t.assert_deep_equal(cnames.toUci({ cname: 'www.lan', target: 'nas.lan', instance: null }),
		                    { cname: 'www.lan', target: 'nas.lan' });
	});

	t.it('creates a section that a PUT of its read leaves as it is', () => {
		let c = box();
		let r = h.create(c, ctx, { id: 'www', cname: 'www.nas.lan', target: 'nas.lan', instance: 'main' });
		t.assert_equal(r.status, 200);
		let u = c._state.uci.dhcp.www;
		t.assert_equal(u['.type'], 'cname');
		t.assert_equal(u.cname, 'www.nas.lan');
		t.assert_equal(u.target, 'nas.lan');
		t.assert_equal(u.instance, 'main');
		let body = h.get_one(c, ctx, 'www').body;
		delete body.runtime;
		t.assert_equal(h.replace(c, ctx, 'www', body).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.www, u);
	});
});

t.describe('dhcp.cnames validate', () => {
	t.it('requires cname and target, as dnsmasq.init skips a cname without either', () => {
		t.assert_deep_equal(fields(cnames.validate({}, null)), [ "cname:required", "target:required" ]);
		t.assert_deep_equal(fields(cnames.validate({ cname: '', target: '' }, null)), [ "cname:required", "target:required" ]);
	});

	t.it('cross-refs instance against dnsmasq sections', () => {
		let c = box({ lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan' } });
		t.assert_equal(length(cnames.validate({ cname: 'www', target: 'nas', instance: 'main' }, c)), 0);
		t.assert_deep_equal(fields(cnames.validate({ cname: 'www', target: 'nas', instance: 'lan' }, c)),
		                    [ "instance:conflict" ]);
	});

	t.it('reads a stored list of one value as that section, and refuses every write while a list of two names none', () => {
		let c = box({ c: { '.type': 'cname', '.anonymous': false, cname: 'www.lan', target: 'nas.lan', instance: [ 'main' ] } });
		t.assert_equal(h.get_one(c, ctx, 'c').body.instance, 'main');
		t.assert_equal(h.patch(c, ctx, 'c', { target: 'nas2.lan' }).status, 200);
		c._state.uci.dhcp.c.instance = [ 'main', 'guest' ];
		t.assert_deep_equal(fields(h.patch(c, ctx, 'c', { target: 'nas3.lan' }).body.errors), [ "instance:conflict" ]);
		t.assert_equal(h.patch(c, ctx, 'c', { target: 'nas3.lan', instance: null }).status, 200);
	});
});

t.describe('dhcp/cnames names', () => {
	t.it('takes the names that LuCI\'s form takes, without a final dot', () => {
		for (let name in [ 'www', 'www.nas.lan', '_dns', '_dns._tcp.lan', 'a', 'x-1.example.com', '1.lan', '123' ]) {
			t.assert_equal(h.create(box(), ctx, { id: 'c', cname: name, target: 'nas.lan' }).status, 200, name);
			t.assert_equal(h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: name }).status, 200, name);
		}
	});

	t.it('refuses in cname the labels that LuCI\'s form refuses there, and takes them in target as LuCI does', () => {
		for (let name in [ 'my_host.lan', 'a-.lan', 'a.-b.lan', 'a..lan' ]) {
			let r = h.create(box(), ctx, { id: 'c', cname: name, target: 'nas.lan' });
			t.assert_deep_equal(fields(r.body.errors), [ "cname:invalid_format" ], name);
			t.assert_equal(h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: name }).status, 200, name);
		}
	});

	t.it('refuses a final dot, from which unbound makes a name that ends with two', () => {
		let r = h.create(box(), ctx, { id: 'c', cname: 'www.lan.', target: 'nas.lan.' });
		t.assert_deep_equal(fields(r.body.errors), [ "cname:invalid_format", "target:invalid_format" ]);
		for (let e in r.body.errors)
			t.assert_true(index(e.message, "no final dot") >= 0, e.field);
	});

	t.it('names in the message of target the rule that a refused name breaks', () => {
		for (let name, rule in { '-nas': 'starts with', 'nas-': 'ends with', 'foo.bar_': 'ends with', '10.0.0.1': 'also hold a letter' }) {
			let r = h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: name });
			t.assert_true(index(r.body.errors[0].message, rule) >= 0, name);
		}
		for (let name in [ 'nas_', '1-2' ])
			t.assert_equal(h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: name }).status, 200, name);
	});

	t.it('refuses a target of digits and dots, as LuCI\'s hostname datatype does', () => {
		let r = h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: '10.0.0.1' });
		t.assert_deep_equal(fields(r.body.errors), [ "target:invalid_format" ]);
	});

	t.it('refuses an alias that points to itself, with which dnsmasq does not start', () => {
		let r = h.create(box(), ctx, { id: 'c', cname: 'www.lan', target: 'WWW.lan' });
		t.assert_deep_equal(fields(r.body.errors), [ "target:conflict" ]);
	});

	t.it('refuses a wildcard or a leading dot, which dnsmasq answers only in an auth-zone or never', () => {
		for (let name in [ '*.nas.lan', '*nas.lan', '.nas.lan' ]) {
			let r = h.create(box(), ctx, { id: 'c', cname: name, target: 'nas.lan' });
			t.assert_equal(r.status, 422, name);
			t.assert_equal(r.body.errors[0].field, 'cname', name);
		}
	});

	t.it('refuses a comma, from which dnsmasq reads a second alias or a TTL', () => {
		let r = h.create(box(), ctx, { id: 'c', cname: 'a.lan,b.lan', target: 'nas.lan' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'cname');
		r = h.create(box(), ctx, { id: 'c', cname: 'a.lan', target: 'nas.lan,300' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'target');
	});

	t.it('refuses a label of more than 63 characters or a name of more than 253, with which dnsmasq does not start', () => {
		let label = (n) => replace(sprintf("%0" + n + "d", 0), /0/g, "a");
		let longest = join(".", [ label(63), label(63), label(63), label(61) ]);
		t.assert_equal(h.create(box(), ctx, { id: 'c', cname: longest, target: 'nas.' + label(63) }).status, 200);
		let r = h.create(box(), ctx, { id: 'c', cname: longest + 'a', target: 'nas.' + label(64) });
		t.assert_deep_equal(fields(r.body.errors), [ "cname:out_of_range", "target:out_of_range" ]);
	});

	t.it('keeps a stored wildcard that a LuCI save wrote, and takes a write of another field', () => {
		let c = box({ c: { '.type': 'cname', '.anonymous': false, cname: '*.nas.lan', target: 'nas.lan' } });
		t.assert_equal(h.get_one(c, ctx, 'c').body.cname, '*.nas.lan');
		t.assert_equal(h.patch(c, ctx, 'c', { target: 'nas2.lan' }).status, 200);
		t.assert_equal(c._state.uci.dhcp.c.cname, '*.nas.lan');
	});

	t.it('reads a list joined with spaces, as dnsmasq.init does, and blocks a write until it is fixed', () => {
		let c = box({ c: { '.type': 'cname', '.anonymous': false, cname: [ 'a.lan', 'b.lan' ], target: 'nas.lan' } });
		t.assert_equal(h.get_one(c, ctx, 'c').body.cname, 'a.lan b.lan');
		let r = h.patch(c, ctx, 'c', { target: 'nas2.lan' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'cname');
		t.assert_equal(h.patch(c, ctx, 'c', { cname: 'a.lan', target: 'nas2.lan' }).status, 200);
		t.assert_equal(c._state.uci.dhcp.c.cname, 'a.lan');
	});
});

t.describe('dhcp/cnames duplicate alias', () => {
	let other = (cname, instance) => ({ o: { '.type': 'cname', '.anonymous': false, cname, target: 'nas.lan', instance } });

	t.it('refuses an alias that another section gives to the same instance, without case or final dot', () => {
		for (let pair in [ [ 'www.lan', null, null ], [ 'WWW.lan.', null, 'main' ], [ 'www.lan', 'main', null ], [ 'www.lan', 'main', 'main' ] ]) {
			let r = h.create(box(other(pair[0], pair[1])), ctx, { id: 'c', cname: 'www.lan', target: 'nas.lan', instance: pair[2] });
			t.assert_equal(r.status, 422, pair);
			t.assert_deep_equal(fields(r.body.errors), [ "cname:conflict" ], pair);
		}
	});

	t.it('takes the same alias for two different instances', () => {
		let r = h.create(box(other('www.lan', 'guest')), ctx, { id: 'c', cname: 'www.lan', target: 'nas.lan', instance: 'main' });
		t.assert_equal(r.status, 200);
	});

	t.it('does not count a section without target, which dnsmasq.init skips', () => {
		let c = box({ o: { '.type': 'cname', '.anonymous': false, cname: 'www.lan' } });
		t.assert_equal(h.create(c, ctx, { id: 'c', cname: 'www.lan', target: 'nas.lan' }).status, 200);
		t.assert_deep_equal(fields(cnames.validate({ cname: 'www.lan' }, box(other('www.lan', null)), 'c')), [ "target:required" ]);
	});

	t.it('does not count a section whose instance names no dnsmasq section, which reaches no instance', () => {
		t.assert_equal(h.create(box(other('www.lan', 'gone')), ctx, { id: 'c', cname: 'www.lan', target: 'nas.lan' }).status, 200);
	});

	t.it('does not count the section that a PATCH changes', () => {
		let c = box({ c: { '.type': 'cname', '.anonymous': false, cname: 'www.lan', target: 'nas.lan' } });
		t.assert_equal(h.patch(c, ctx, 'c', { target: 'nas2.lan' }).status, 200);
	});
});
