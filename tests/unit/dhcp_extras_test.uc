let t = require('harness');
let ubus = require('bus');
let handler = require('handler');
let servers = loadfile('src/resources/dhcp.servers.uc')();
let dnsmasq = loadfile('src/resources/dhcp.dnsmasq.uc')();
let odhcpd = loadfile('src/resources/dhcp.odhcpd.uc')();
let hosts = loadfile('src/resources/dhcp.hosts.uc')();

function full_validate(r, body, conn) {
	let out = [];
	for (let e in handler.check_schema_types(handler.request_properties(r.schema_properties), body)) push(out, e);
	for (let e in r.validate(body, conn)) push(out, e);
	return out;
}

t.describe('dhcp.servers contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(servers.package, "dhcp");
		t.assert_equal(servers.type, "dhcp");
		t.assert_equal(servers.reload, null);
		t.assert_deep_equal(servers.reload_if_running, ["dnsmasq", "odhcpd", "unbound"]);
	});
});

// procd reloads dnsmasq, odhcpd and unbound on a LuCI save of dhcp only while they run, and a
// commit through libuci fires none of their triggers. A PATCH of ra answered 200 while odhcpd kept
// its old config, the reload of dnsmasq.init started a dnsmasq that the operator stopped, and a
// write on a router without dnsmasq answered 503.
t.describe('a dhcp write reloads each daemon that reads it while procd runs it', () => {
	let ctx = { request_id: "01hx0000000000000000000000" };
	const WRITES = {
		servers: [ "dnsmasq,odhcpd,unbound", (c, tx) => handler.make(servers, { tx }).patch(c, ctx, 'lan', { ra: 'server' }) ],
		hosts: [ "dnsmasq,odhcpd,unbound", (c, tx) => handler.make(hosts, { tx }).patch(c, ctx, 'printer', { name: 'printer2' }) ],
		dnsmasq: [ "dnsmasq,unbound", (c, tx) => handler.make_singleton(dnsmasq, { tx }).patch(c, ctx, { domain: 'home.arpa' }) ],
		odhcpd: [ "odhcpd,dnsmasq,unbound", (c, tx) => handler.make_singleton(odhcpd, { tx }).patch(c, ctx, { maindhcp: true }) ],
	};
	function write(name, missing, stopped, watch) {
		let ran = [];
		let tx = { acquire: () => ({}), release: () => null, watch: watch ?? (() => null),
		           reload: (s) => { push(ran, ...s); return null; },
		           check_services: (s) => (length(filter(s, (svc) => index(missing, svc) >= 0)) > 0)
		                                  ? "init script not found" : null };
		let c = ubus.stub({ uci: { dhcp: {
			lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', ra: 'disabled' },
			printer: { '.type': 'host', '.anonymous': false, name: 'printer', mac: 'aa:bb:cc:dd:ee:ff', ip: '192.168.1.50' },
			main: { '.type': 'dnsmasq', '.anonymous': false, domain: 'lan' },
			odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0' },
		} } });
		c.set_ubus_response("service", "list", (stopped == null) ? { _error: "ubus call service.list: Request timed out" }
		                                       : (a) => (index(stopped, a.name) >= 0) ? {}
		                                                  : { [a.name]: { instances: { [a.name]: { running: true, pid: 10 } },
		                                                                  triggers: [ [ "config.change", [ "if", [ "eq", "package", "dhcp" ], [ "run_script", "/etc/init.d/" + a.name, "reload" ] ], 1000 ] ] } });
		let r = WRITES[name][1](c, tx);
		return { status: r.status, header: r.headers["X-Reload-Services"], ran: join(",", ran),
		         reload: r.headers["X-Reload-Status"] };
	}
	let without = (list, svc) => join(",", filter(split(list, ","), (s) => s != svc));

	t.it('reloads and names each one that procd runs', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], []), { status: 200, header: w[0], ran: w[0], reload: "ok" }, name);
	});

	t.it('does not reload a stopped dnsmasq, which the reload of dnsmasq.init would start', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], [ "dnsmasq" ]),
			                    { status: 200, header: without(w[0], "dnsmasq"), ran: without(w[0], "dnsmasq"), reload: "ok" }, name);
	});

	t.it('skips a stopped unbound or odhcpd the same way', () => {
		for (let svc in [ "unbound", "odhcpd" ])
			for (let name, w in WRITES)
				t.assert_deep_equal(write(name, [], [ svc ]),
				                    { status: 200, header: without(w[0], svc), ran: without(w[0], svc), reload: "ok" }, name);
	});

	t.it('answers 200 on a router without dnsmasq or without odhcpd, where it answered 503', () => {
		for (let svc in [ "dnsmasq", "odhcpd" ])
			for (let name, w in WRITES)
				t.assert_deep_equal(write(name, [ svc ], []),
				                    { status: 200, header: without(w[0], svc), ran: without(w[0], svc), reload: "ok" }, name);
	});

	t.it('reloads nothing when none of them runs, and says so', () => {
		for (let name in WRITES)
			t.assert_deep_equal(write(name, [], [ "dnsmasq", "odhcpd", "unbound" ]),
			                    { status: 200, header: null, ran: "", reload: "no_reload" }, name);
	});

	// A ubus call that fails or times out tells nothing about the daemons, and skipping them answered
	// 2xx with no_reload while each kept its old config.
	t.it('reloads each of them when the service list call fails', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], null), { status: 200, header: w[0], ran: w[0], reload: "ok" }, name);
	});

	t.it('answers unverified when the dnsmasq check does not finish, and keeps the write', () => {
		let unfinished = () => () => ({ unverified: "dnsmasq --test did not finish on its config main" });
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], [], unfinished), { status: 200, header: w[0], ran: w[0], reload: "unverified" }, name);
	});
});

t.describe('dhcp.servers.validate', () => {
	t.it('rejects missing interface', () => {
		let errs = servers.validate({ start: 100, limit: 50 }, null);
		t.assert_equal(errs[0].field, "interface");
		t.assert_equal(errs[0].code, "required");
	});
	t.it('rejects bad leasetime', () => {
		let errs = full_validate(servers, { interface: 'lan', leasetime: 'forever' }, null);
		let le = filter(errs, function(e) { return e.field == "leasetime"; });
		t.assert_equal(le[0].code, "invalid_format");
	});
	t.it('rejects bad ra enum', () => {
		let errs = servers.validate({ interface: 'lan', ra: 'bogus' }, null);
		let re = filter(errs, function(e) { return e.field == "ra"; });
		t.assert_equal(re[0].code, "not_in_enum");
	});
	t.it('accepts dangling interface refs (stock OpenWrt ships dhcp.wan against absent network.wan on x86)', () => {
		let conn = ubus.stub({ uci: { network: {
			lan: { '.type': 'interface' },
		} } });
		let errs = servers.validate({ interface: 'wan' }, conn);
		let ie = filter(errs, function(e) { return e.field == "interface"; });
		t.assert_equal(length(ie), 0);
	});
});

t.describe('dhcp.dnsmasq contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(dnsmasq.package, "dhcp");
		t.assert_equal(dnsmasq.type, "dnsmasq");
		t.assert_equal(dnsmasq.reload, null);
		t.assert_deep_equal(dnsmasq.reload_if_running, ["dnsmasq", "unbound"]);
	});
});

t.describe('dhcp.dnsmasq.fromUci', () => {
	t.it('normalizes booleans + surfaces server/address lists', () => {
		let r = dnsmasq.fromUci({
			'.name': 'cfg01', '.type': 'dnsmasq',
			noresolv: '1', server: ['127.0.0.1#5353'],
			address: ['/int.example/192.168.1.1'],
		});
		t.assert_true(r.noresolv);
		t.assert_deep_equal(r.server, ['127.0.0.1#5353']);
		t.assert_deep_equal(r.address, ['/int.example/192.168.1.1']);
	});
});

// dnsmasq.init passes server and address with config_list_foreach, which reads only the entries of
// a list, so dnsmasq gets nothing from an option.
t.describe('dhcp.dnsmasq server and address', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make_singleton(dnsmasq, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: { dhcp: { main: { '.type': 'dnsmasq', '.anonymous': false, ...opts } } } });
	let two = (o) => [ o.server, o.address ];

	t.it('reads an option as null and a list as its entries', () => {
		t.assert_deep_equal(two(h.get(stored({ server: '192.0.2.53', address: '/x.lan/192.0.2.1' }), ctx).body), [ null, null ]);
		t.assert_deep_equal(two(h.get(stored({ server: [ '192.0.2.53' ], address: [ '/x.lan/192.0.2.1' ] }), ctx).body),
		                    [ [ '192.0.2.53' ], [ '/x.lan/192.0.2.1' ] ]);
	});

	t.it('a PATCH of the read keeps the option, and a PATCH of a list stores the list in its place', () => {
		let c = stored({ server: '192.0.2.53', address: '/x.lan/192.0.2.1' });
		let body = h.get(c, ctx).body;
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.patch(c, ctx, body).status, 200);
		t.assert_deep_equal(two(c._state.uci.dhcp.main), [ '192.0.2.53', '/x.lan/192.0.2.1' ]);
		t.assert_equal(h.patch(c, ctx, { server: [ '192.0.2.54' ] }).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.main.server, [ '192.0.2.54' ]);
	});
});

t.describe('dhcp.dnsmasq.validate', () => {
	t.it('rejects port out of range', () => {
		let errs = full_validate(dnsmasq, { port: 99999 }, null);
		let pe = filter(errs, function(e) { return e.field == "port"; });
		t.assert_equal(pe[0].code, "out_of_range");
	});
	t.it('accepts a minimal recursive setup', () => {
		let errs = dnsmasq.validate({
			domain: 'home.arpa', local: '/home.arpa/',
			noresolv: true, server: ['127.0.0.1#5353'],
		});
		t.assert_equal(length(errs), 0);
	});
});

t.describe('dhcp.odhcpd contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(odhcpd.package, "dhcp");
		t.assert_equal(odhcpd.type, "odhcpd");
		t.assert_equal(odhcpd.reload, null);
		t.assert_deep_equal(odhcpd.reload_if_running, ["odhcpd", "dnsmasq", "unbound"]);
	});
	// odhcpd keeps the low 3 bits of any number.
	t.it('takes a loglevel outside 0 to 7, which odhcpd masks', () => {
		t.assert_deep_equal(filter(full_validate(odhcpd, { loglevel: 10 }, null), (e) => e.field == "loglevel"), []);
	});

	// odhcpd takes 1 and true, and dnsmasq.init a number above 0 in the section named odhcpd.
	t.it('reads maindhcp true only for a 1 in the section named odhcpd, which both daemons take', () => {
		let read = (v, name) => odhcpd.fromUci({ '.name': name ?? 'odhcpd', '.type': 'odhcpd', maindhcp: v }).maindhcp;
		t.assert_true(read('1'));
		for (let v in [ null, '0', 'true', 'yes', 'on', 'enabled', '2', '01', ' 1', [ '1' ] ])
			t.assert_false(read(v), sprintf("%J", v));
		t.assert_false(read('1', 'cfg01'));
	});

	// odhcpd keeps main_dhcpv4 across a reload when the option is absent or holds a value that its
	// converter drops, so a write that names the field stores 1 or 0, also when the read gives it.
	t.it('a PATCH that names maindhcp stores 1 or 0 over any other value, and one that does not keeps it', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let stored = (v) => ubus.stub({ uci: { dhcp: { odhcpd: { '.type': 'odhcpd', '.anonymous': false, leasefile: '/tmp/x',
		                                                         ...((v != null) ? { maindhcp: v } : {}) } } } });
		for (let c in [ [ 'true', false, '0' ], [ 'yes', false, '0' ], [ null, false, '0' ], [ '2', true, '1' ], [ '0', false, '0' ] ]) {
			let conn = stored(c[0]);
			t.assert_equal(h.patch(conn, ctx, { maindhcp: c[1] }).status, 200, sprintf("%J", c));
			t.assert_equal(conn._state.uci.dhcp.odhcpd.maindhcp, c[2], sprintf("%J", c));
		}
		let conn = stored('true');
		t.assert_equal(h.patch(conn, ctx, { leasefile: '/tmp/y' }).status, 200);
		t.assert_equal(conn._state.uci.dhcp.odhcpd.maindhcp, 'true');
		t.assert_equal(h.patch(conn, ctx, { maindhcp: null }).status, 200);
		t.assert_false(exists(conn._state.uci.dhcp.odhcpd, 'maindhcp'));
	});

	// odhcpd applies each odhcpd section in order, while unbound of OpenWrt 25.12 reads the first one,
	// which uapi models (#520).
	t.it('reads and writes the first section, and the sweep lists each field that a later section sets', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let later = { '.type': 'odhcpd', '.anonymous': true, hostsdir: '/tmp/hosts' };
		for (let k in keys(odhcpd.schema_properties)) later[k] = '1';
		let conn = ubus.stub({ uci: { dhcp: {
			odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0', loglevel: '4' },
			cfg02a1b2: later,
		} } });
		t.assert_deep_equal(map(h.sweep(conn), (e) => [ e.id, sort(map(e.errors, (x) => x.field)) ]),
		                    [ [ 'odhcpd', sort(keys(odhcpd.schema_properties)) ] ]);
		let notes = map(h.sweep(conn)[0].errors, (x) => [ x.field, index(x.message, 'cfg02a1b2') >= 0,
		                                                 index(x.message, 'odhcpd of OpenWrt 25.12 uses') >= 0 &&
		                                                 index(x.message, 'odhcpd of OpenWrt main ignores') >= 0 ]);
		t.assert_deep_equal(notes, [ [ 'maindhcp', true, false ], [ 'leasedir', true, false ],
		                             [ 'leasefile', true, true ], [ 'leasetrigger', true, true ],
		                             [ 'loglevel', true, false ] ]);
		conn._state.uci.dhcp.cfg02a1b2 = { '.type': 'odhcpd', '.anonymous': true, maindhcp: 'yes',
		                                   loglevel: '7 ', leasefile: [ '/tmp/a', '/tmp/b' ] };
		t.assert_deep_equal(h.sweep(conn), []);
		conn._state.uci.dhcp.cfg02a1b2 = { '.type': 'odhcpd', '.anonymous': true, maindhcp: 'false', loglevel: '' };
		t.assert_deep_equal(map(h.sweep(conn)[0].errors, (x) => x.field), [ 'maindhcp', 'loglevel' ]);
		conn._state.uci.dhcp.cfg02a1b2 = later;
		t.assert_equal(h.get(conn, ctx).body.loglevel, 4);
		t.assert_equal(h.patch(conn, ctx, { loglevel: 5 }).status, 200);
		t.assert_deep_equal([ conn._state.uci.dhcp.odhcpd.loglevel, conn._state.uci.dhcp.cfg02a1b2.loglevel ], [ '5', '1' ]);
		delete conn._state.uci.dhcp.cfg02a1b2;
		t.assert_deep_equal(h.sweep(conn), []);
	});

	t.it('reads, writes and removes leasedir, which odhcpd of OpenWrt main takes in place of leasefile', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let conn = ubus.stub({ uci: { dhcp: { odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0',
		                                                 leasedir: '/tmp/odhcpd/leases' } } } });
		t.assert_equal(h.get(conn, ctx).body.leasedir, '/tmp/odhcpd/leases');
		t.assert_equal(h.patch(conn, ctx, { leasedir: '/tmp/leases' }).status, 200);
		t.assert_equal(conn._state.uci.dhcp.odhcpd.leasedir, '/tmp/leases');
		t.assert_equal(h.patch(conn, ctx, { leasedir: null }).status, 200);
		t.assert_false(exists(conn._state.uci.dhcp.odhcpd, 'leasedir'));
		t.assert_equal(h.get(conn, ctx).body.leasedir, null);
	});
});

// LuCI writes `list domain`, which the read answered as an array where the schema declares a
// string, so a PUT of the read answered 422.
t.describe('dhcp.servers domain', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };

	t.it('reads a list as its words joined with spaces, and a PUT of the read keeps them', () => {
		let c = ubus.stub({ uci: {
			dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', domain: [ 'lan', 'home.arpa' ] } },
			network: { lan: { '.type': 'interface' } },
		} });
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_equal(body.domain, 'lan home.arpa');
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_equal(c._state.uci.dhcp.lan.domain, 'lan home.arpa');
	});
});

// dnsmasq.init splits an option into words and passes each entry of a list whole. A read of the
// option as one entry made a PUT store it as one list entry, and dnsmasq refuses that line.
t.describe('dhcp.servers dhcp_option', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (v) => ubus.stub({ uci: {
		dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', dhcp_option: v } },
		network: { lan: { '.type': 'interface' } },
	} });

	t.it('reads an option as its words, and a PUT of the read stores them as a list', () => {
		let c = stored('3,1.2.3.4 6,8.8.8.8');
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_deep_equal(body.dhcp_option, [ '3,1.2.3.4', '6,8.8.8.8' ]);
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, [ '3,1.2.3.4', '6,8.8.8.8' ]);
	});

	t.it('reads each entry of a list whole', () => {
		t.assert_deep_equal(h.get_one(stored([ '67,"a b"', '3,1.2.3.4' ]), ctx, 'lan').body.dhcp_option,
		                    [ '67,"a b"', '3,1.2.3.4' ]);
	});

	// dnsmasq read `dhcp-option=lan,3,10.99.0.1 6,10.99.0.1` as option 3, refused the address
	// `10.99.0.1 6`, and did not start, while the write answered 200.
	t.it('refuses an entry that holds a second option, and takes a text option with spaces', () => {
		let c = stored([ '3,10.99.0.1' ]);
		let r = h.patch(c, ctx, 'lan', { dhcp_option: [ '3,10.99.0.1', '3,10.99.0.1 6,10.99.0.1' ] });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'dhcp_option[1]');
		t.assert_equal(r.body.errors[0].code, 'invalid_format');
		t.assert_true(index(r.body.errors[0].message, 'reads each entry as one option') >= 0);
		t.assert_true(index(r.body.errors[0].message, 'its own entry') >= 0);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, [ '3,10.99.0.1' ]);
		let opts = [ '3,10.99.0.1', '6,10.99.0.1', '15,my domain', '15,my 6,domain', '15,"a 6,b"' ];
		t.assert_equal(h.patch(c, ctx, 'lan', { dhcp_option: opts }).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, opts);
	});

	// LuCI stores any entry, so a section can hold one that the rule refuses. v4 (#308):
	// LuCI's model, such a stored entry blocks every write of the section until one replaces
	// it, not only a write that changes the option.
	t.it('refuses a write that leaves such a stored entry as it is, and the sweep lists the entry', () => {
		let c = stored([ '3,10.99.0.1 6,10.99.0.1' ]);
		let r = h.patch(c, ctx, 'lan', { leasetime: '1h' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'dhcp_option[0]', 'invalid_format' ] ]);
		t.assert_equal(h.patch(c, ctx, 'lan', { dhcp_option: [ '3,10.99.0.1 6,10.99.0.1', '3,1.2.3.4' ] }).status, 422);
		t.assert_deep_equal(map(h.sweep(c), (s) => [ s.id, map(s.errors, (e) => [ e.field, e.live ]) ]),
		                    [ [ 'lan', [ [ 'dhcp_option[0]', true ] ] ] ]);
	});

	// dnsmasq.init writes no option of an ignored section, so the entry does not stop dnsmasq
	// until a write clears `ignore`, and the sweep still lists it as not live.
	t.it('refuses a write that clears ignore on a section that holds such an entry', () => {
		let c = stored([ '3,10.99.0.1 6,10.99.0.1' ]);
		c._state.uci.dhcp.lan.ignore = '1';
		// v4 (#308): the stored entry blocks the write even while ignore keeps it dormant.
		let w = h.patch(c, ctx, 'lan', { leasetime: '1h' });
		t.assert_equal(w.status, 422, w.body);
		t.assert_deep_equal(map(w.body.errors, (e) => [ e.field, e.code ]), [ [ 'dhcp_option[0]', 'invalid_format' ] ]);
		t.assert_deep_equal(map(h.sweep(c)[0].errors, (e) => e.live), [ false ]);
		let r = h.patch(c, ctx, 'lan', { ignore: false });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'dhcp_option[0]');
		t.assert_equal(c._state.uci.dhcp.lan.ignore, '1');
	});
});

// odhcpd.defaults writes these options into the stock lan section, and a PUT removed every option
// that the resource did not model, so the router advertisements lost the managed flag.
t.describe('dhcp.servers dhcpv4, ra_flags and ra_slaac', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: {
		dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', ...opts } },
		network: { lan: { '.type': 'interface' } },
	} });
	let three = (o) => [ o.dhcpv4, o.ra_flags, o.ra_slaac ];

	t.it('a PUT of the read of the stock lan keeps them', () => {
		let c = stored({ dhcpv4: 'server', ra_slaac: '1', ra_flags: [ 'managed-config', 'other-config' ] });
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_deep_equal(three(body), [ 'server', [ 'managed-config', 'other-config' ], true ]);
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_deep_equal(three(c._state.uci.dhcp.lan), [ 'server', [ 'managed-config', 'other-config' ], '1' ]);
	});

	t.it('a PUT of the read keeps a dhcpv4 mode that LuCI does not offer', () => {
		let c = stored({ dhcpv4: 'relay' });
		let body = h.get_one(c, ctx, 'lan').body;
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_equal(c._state.uci.dhcp.lan.dhcpv4, 'relay');
	});

	t.it('reads what odhcpd takes when they are absent', () => {
		t.assert_deep_equal(three(h.get_one(stored({}), ctx, 'lan').body), [ null, null, true ]);
	});

	// uci's blob converter drops a bool other than 1, true, 0 and false, and odhcpd keeps its default.
	t.it('reads ra_slaac as odhcpd does', () => {
		for (let v in [ [ '0', false ], [ 'false', false ], [ 'no', true ], [ 'off', true ], [ '1', true ] ])
			t.assert_equal(h.get_one(stored({ ra_slaac: v[0] }), ctx, 'lan').body.ra_slaac, v[1]);
	});

	t.it('reads an ra_flags option as its words', () => {
		t.assert_deep_equal(h.get_one(stored({ ra_flags: 'managed-config other-config' }), ctx, 'lan').body.ra_flags,
		                    [ 'managed-config', 'other-config' ]);
	});

	// uci's blob converter gives odhcpd the words of an option split at spaces and tabs, or each
	// list entry whole, and odhcpd stops at the first word that is no flag. Read as null or as the
	// raw words, a PUT of the read removed the option or stored flags that odhcpd did not set.
	t.it('reads the ra_flags that odhcpd sets, and a PUT of the read stores them', () => {
		for (let v in [ [ '  ', [ 'none' ] ], [ '\t', [ 'none' ] ], [ [ '  ' ], [ 'none' ] ], [ 'managed-config\n', [ 'none' ] ],
		                [ 'managed-config other-config\n', [ 'managed-config' ] ], [ [ 'none', 'other-config' ], [ 'other-config' ] ] ]) {
			let c = stored({ ra_flags: v[0] });
			let body = h.get_one(c, ctx, 'lan').body;
			t.assert_deep_equal(body.ra_flags, v[1], sprintf("%J", v[0]));
			t.assert_equal(h.patch(c, ctx, 'lan', { leasetime: '24h' }).status, 200);
			t.assert_deep_equal(c._state.uci.dhcp.lan.ra_flags, v[0]);
			for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
			t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
			t.assert_deep_equal(c._state.uci.dhcp.lan.ra_flags, v[1]);
		}
	});

	t.it('stores none, and removes ra_flags for []', () => {
		let c = stored({ ra_flags: [ 'managed-config' ] });
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_flags: [ 'none' ], ra_slaac: false }).status, 200);
		t.assert_deep_equal([ c._state.uci.dhcp.lan.ra_flags, c._state.uci.dhcp.lan.ra_slaac ], [ [ 'none' ], '0' ]);
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_flags: [] }).status, 200);
		t.assert_false(exists(c._state.uci.dhcp.lan, 'ra_flags'));
	});

	t.it('refuses a flag or a dhcpv4 mode that odhcpd does not take', () => {
		let r = h.patch(stored({}), ctx, 'lan', { dhcpv4: 'on', ra_flags: [ 'other-config', 'M' ] });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(sort(map(r.body.errors, (e) => e.field + ' ' + e.code)),
		                    [ 'dhcpv4 not_in_enum', 'ra_flags[1] not_in_enum' ]);
	});
});
