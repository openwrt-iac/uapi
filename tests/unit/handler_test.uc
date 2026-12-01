let t = require('harness');
let ubus = require('bus');
let handler = require('handler');
let errors = require('errors');
let rules_mod = loadfile('src/resources/firewall.rules.uc')();
let reload_calls = [];
function record_reload(services) { push(reload_calls, services); return null; }
let rules = handler.make(rules_mod, {
	tx: {
		acquire: function() { return {}; },
		release: function() {},
		reload: record_reload,
		check_services: function() { return null; },
	},
});

function ctx() { return { request_id: "01hx0000000000000000000000" }; }

function with_zones() {
	return ubus.stub({
		uci: {
			firewall: {
				z_lan: { '.type': 'zone', name: 'lan' },
				z_wan: { '.type': 'zone', name: 'wan' },
			}
		},
	});
}

t.describe('handler.list', () => {
	t.it('returns 200 with an empty list when no sections exist', () => {
		let c = with_zones();
		let r = rules.list(c, ctx(), {});
		t.assert_equal(r.status, 200);
		t.assert_deep_equal(r.body, []);
	});

	t.it('returns rules in fromUci shape', () => {
		let c = with_zones();
		c._state.uci.firewall.r1 = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan',
		};
		let r = rules.list(c, ctx(), {});
		t.assert_equal(length(r.body), 1);
		t.assert_equal(r.body[0].target, 'ACCEPT');
	});

	// 3.x ignored a managed other than true or false and listed every section.
	t.it('answers 400 to a managed other than true or false', () => {
		let c = with_zones();
		let r = rules.list(c, ctx(), { managed: "yes" });
		t.assert_deep_equal([ r.status, r.body.code ], [ 400, "bad_request" ]);
		t.assert_equal(rules.list(c, ctx(), { managed: "True" }).status, 400);
		t.assert_equal(rules.list(c, ctx(), { managed: "" }).status, 400);
	});

	t.it('filters by managed=true', () => {
		let c = with_zones();
		c._state.uci.firewall.cfg9 = { '.type': 'rule', '.anonymous': true, target: 'DROP', src: 'wan' };
		c._state.uci.firewall.r1   = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' };
		let r = rules.list(c, ctx(), { managed: "true" });
		t.assert_equal(length(r.body), 1);
		t.assert_true(r.body[0].managed);
	});

	t.it('filters by managed=false', () => {
		let c = with_zones();
		c._state.uci.firewall.cfg9 = { '.type': 'rule', '.anonymous': true, target: 'DROP', src: 'wan' };
		c._state.uci.firewall.r1   = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' };
		let r = rules.list(c, ctx(), { managed: "false" });
		t.assert_equal(length(r.body), 1);
		t.assert_false(r.body[0].managed);
	});

	// The link to the next page dropped managed, so the second page listed the managed sections too.
	t.it('keeps managed in the link to the next page', () => {
		let c = with_zones();
		c._state.uci.firewall.cfg01 = { '.type': 'rule', '.anonymous': true, target: 'DROP', src: 'wan' };
		c._state.uci.firewall.r_a   = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' };
		c._state.uci.firewall.cfg02 = { '.type': 'rule', '.anonymous': true, target: 'REJECT', src: 'wan' };
		let r = rules.list(c, ctx(), { managed: "false", limit: "1" });
		t.assert_true(match(r.headers["Link"], /^<\?cursor=c_cfg01\.[0-9a-f]+&limit=1&managed=false>; rel="next"$/));
		let next = {};
		for (let kv in split(match(r.headers["Link"], /^<\?([^>]*)>/)[1], "&")) {
			let p = split(kv, "=", 2);
			next[p[0]] = p[1];
		}
		t.assert_deep_equal(map(rules.list(c, ctx(), next).body, (s) => s.id), [ "cfg02" ]);
	});
});

t.describe('handler.list pagination', () => {
	function seed_many(c, n) {
		for (let i = 0; i < n; i++) {
			c._state.uci.firewall["r_" + sprintf("%02d", i)] = {
				'.type': 'rule', '.anonymous': false,
				target: 'ACCEPT', src: 'wan', name: "rule_" + i,
			};
		}
	}

	t.it('returns the full list when below the default page size', () => {
		let c = with_zones();
		seed_many(c, 5);
		let r = rules.list(c, ctx(), {});
		t.assert_equal(length(r.body), 5);
		t.assert_equal(r.headers["X-Next-Cursor"], null);
	});

	t.it('honors ?limit=N and emits a next cursor when there are more', () => {
		let c = with_zones();
		seed_many(c, 6);
		let r = rules.list(c, ctx(), { limit: "2" });
		t.assert_equal(length(r.body), 2);
		t.assert_true(r.headers["X-Next-Cursor"] != null);
		t.assert_true(index(r.headers.Link, "rel=\"next\"") >= 0);
	});

	t.it('follows the next cursor across pages', () => {
		let c = with_zones();
		seed_many(c, 5);
		let p1 = rules.list(c, ctx(), { limit: "2" });
		let nxt = p1.headers["X-Next-Cursor"];
		let p2 = rules.list(c, ctx(), { limit: "2", cursor: nxt });
		t.assert_equal(length(p2.body), 2);
		t.assert_true(p2.body[0].id != p1.body[length(p1.body) - 1].id);
	});

	// libuci names an anonymous section from its position, so after a delete of the first rule the
	// cursor c_cfg0592bd named the third rule, and the second page skipped it.
	t.it('refuses a cursor on an anonymous section once an earlier section is deleted', () => {
		function firewall(names) {
			let c = with_zones();
			for (let i, n in names)
				c._state.uci.firewall[sprintf("cfg%02x92bd", i + 4)] = {
					'.type': 'rule', '.anonymous': true, target: 'ACCEPT', src: 'wan', name: n,
				};
			return c;
		}
		let p1 = rules.list(firewall([ "a", "b", "c", "d" ]), ctx(), { limit: "2" });
		let cursor = p1.headers["X-Next-Cursor"];
		t.assert_true(match(cursor, /^c_cfg0592bd\.[0-9a-f]+$/));
		let p2 = rules.list(firewall([ "a", "b", "c", "d" ]), ctx(), { limit: "2", cursor: cursor });
		t.assert_deep_equal(map(p2.body, (s) => s.name), [ "c", "d" ]);
		p2 = rules.list(firewall([ "a", "b", "c" ]), ctx(), { limit: "2", cursor: cursor });
		t.assert_deep_equal(map(p2.body, (s) => s.name), [ "c" ]);
		let r = rules.list(firewall([ "b", "c", "d" ]), ctx(), { limit: "2", cursor: cursor });
		t.assert_deep_equal([ r.status, r.body.code ], [ 400, "invalid_cursor" ]);
		r = rules.list(firewall([ "a", "b", "c", "d" ]), ctx(), { limit: "2", cursor: "c_cfg0592bd" });
		t.assert_deep_equal([ r.status, r.body.code ], [ 400, "invalid_cursor" ]);
	});

	t.it('rejects a cursor whose id is not in the current result', () => {
		let c = with_zones();
		seed_many(c, 3);
		let r = rules.list(c, ctx(), { cursor: "c_r_99" });
		t.assert_equal(r.status, 400);
		t.assert_equal(r.body.code, "invalid_cursor");
	});

	t.it('rejects a malformed cursor', () => {
		let c = with_zones();
		seed_many(c, 3);
		let r = rules.list(c, ctx(), { cursor: "not-our-shape" });
		t.assert_equal(r.body.code, "invalid_cursor");
	});

	// 3.x read an empty cursor as the first page, a value that the cursor pattern of the spec refuses.
	t.it('rejects an empty cursor', () => {
		let c = with_zones();
		seed_many(c, 3);
		let r = rules.list(c, ctx(), { cursor: "" });
		t.assert_deep_equal([ r.status, r.body.code ], [ 400, "invalid_cursor" ]);
	});

	t.it('rejects limit outside 1..500', () => {
		let c = with_zones();
		seed_many(c, 3);
		t.assert_equal(rules.list(c, ctx(), { limit: "0" }).status, 400);
		t.assert_equal(rules.list(c, ctx(), { limit: "501" }).status, 400);
	});

	// No list declared limit and cursor, the read-only lists did not declare Link and X-Next-Cursor,
	// and the pattern of X-Next-Cursor refused the cursor of a lease.
	t.it('declares limit, cursor and the paging headers on each list that pages', () => {
		let spec = json(require('fs').readfile("build/openapi.json"));
		let paged = [];
		for (let path, item in spec.paths) {
			let ok = item.get?.responses?.["200"];
			if (ok?.content?.["application/json"]?.schema?.type != "array") continue;
			let names = map(item.get.parameters ?? [], (p) => p.name);
			let declared = [ index(names, "limit") >= 0, index(names, "cursor") >= 0,
			                 ok.headers?.Link != null, ok.headers?.["X-Next-Cursor"] != null ];
			t.assert_true(length(uniq(declared)) == 1, path);
			if (!declared[0]) continue;
			push(paged, path);
			let limit = filter(item.get.parameters, (p) => p.name == "limit")[0].schema;
			let cursor = filter(item.get.parameters, (p) => p.name == "cursor")[0].schema;
			t.assert_deep_equal([ limit.minimum, limit.maximum, cursor.pattern ],
			                    [ 1, 500, spec.components.headers.XNextCursor.schema.pattern ], path);
		}
		for (let p in [ "/firewall/rules", "/dhcp/leases", "/network/wireguard_kernel_peers" ])
			t.assert_true(index(paged, p) >= 0, p);
		let re = regexp(spec.components.headers.XNextCursor.schema.pattern);
		t.assert_true(match("c_192.168.1.10", re) && match("c_fd99::1", re) && match("c_01hx0000000000000000000000", re));
	});
});

t.describe('handler.get_one', () => {
	t.it('returns 404 when id is unknown', () => {
		let c = with_zones();
		let r = rules.get_one(c, ctx(), 'r_missing');
		t.assert_equal(r.status, 404);
		t.assert_equal(r.body.code, 'not_found');
	});

	t.it('returns 404 when section is wrong type', () => {
		let c = with_zones();
		let r = rules.get_one(c, ctx(), 'z_lan');
		t.assert_equal(r.status, 404);
	});

	t.it('returns 200 with the rule body', () => {
		let c = with_zones();
		c._state.uci.firewall.r_x = {
			'.type': 'rule', '.anonymous': false,
			target: 'REJECT', src: 'lan',
		};
		let r = rules.get_one(c, ctx(), 'r_x');
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.id, 'r_x');
		t.assert_equal(r.body.target, 'REJECT');
	});
});

t.describe('handler.create', () => {
	t.it('returns 422 with field errors for an invalid body', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), { target: "BOGUS", match: { family: "ipxx" } });
		t.assert_equal(r.status, 422);
		t.assert_true(length(r.body.errors) >= 2);
	});

	t.it('creates a named rule and returns the created body', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: 'ACCEPT',
			match: { src_zone: 'wan', dest_port: ['22'], proto: ['tcp'] },
		});
		t.assert_equal(r.status, 200);
		t.assert_true(r.body.managed);
		t.assert_match(r.body.id, /^r_[0-9a-z]{26}$/);
		t.assert_equal(r.body.target, 'ACCEPT');
		t.assert_deep_equal(r.body.match.dest_port, ['22']);
	});

	t.it('records the new section in uci and reloads firewall', () => {
		let c = with_zones();
		let before = length(reload_calls);
		rules.create(c, ctx(), { target: 'ACCEPT', match: { src_zone: 'wan' } });
		let added = keys(c._state.uci.firewall);
		let new_ids = filter(added, function(k) { return substr(k, 0, 2) == "r_"; });
		t.assert_equal(length(new_ids), 1);
		t.assert_equal(length(reload_calls), before + 1);
		t.assert_deep_equal(reload_calls[length(reload_calls) - 1], ["firewall"]);
	});

	t.it('reports conflict when src_zone does not exist', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: 'ACCEPT', match: { src_zone: 'nope' },
		});
		t.assert_equal(r.status, 422);
		let conflict_errs = filter(r.body.errors, function(e) { return e.code == "conflict"; });
		t.assert_equal(length(conflict_errs), 1);
	});

	// 2.2.0: every CRUD resource accepts optional `id` at create.
	t.it('accepts caller-supplied id and uses it as the section name', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			id: 'allow_ssh',
			target: 'ACCEPT',
			match: { src_zone: 'wan', dest_port: ['22'], proto: ['tcp'] },
		});
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.id, 'allow_ssh');
		t.assert_true(!!c._state.uci.firewall.allow_ssh);
	});

	t.it('rejects caller-supplied id that collides with an existing section in the package', () => {
		// z_lan already exists as a zone in with_zones(); a rule trying to
		// take that name should 422 with a clean "conflict" code, not let
		// uci fail mid-commit.
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			id: 'z_lan',
			target: 'ACCEPT',
			match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 422);
		let id_errs = filter(r.body.errors, function(e) { return e.field == "id" && e.code == "conflict"; });
		t.assert_equal(length(id_errs), 1);
	});

	t.it('rejects caller-supplied id that fails uci section-name charset rules', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			id: '0bad',
			target: 'ACCEPT',
			match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 422);
		let id_errs = filter(r.body.errors, function(e) { return e.field == "id" && e.code == "invalid_format"; });
		t.assert_equal(length(id_errs), 1);
	});

	t.it('rejects empty-string id', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			id: '',
			target: 'ACCEPT',
			match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 422);
		let id_errs = filter(r.body.errors, function(e) { return e.field == "id" && e.code == "invalid_format"; });
		t.assert_equal(length(id_errs), 1);
	});

	t.it('rejects id longer than the 32-char framework cap', () => {
		let c = with_zones();
		let too_long = '';
		for (let i = 0; i < 33; i++) too_long += 'a';
		let r = rules.create(c, ctx(), {
			id: too_long,
			target: 'ACCEPT',
			match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 422);
		let id_errs = filter(r.body.errors, function(e) { return e.field == "id" && e.code == "invalid_format"; });
		t.assert_equal(length(id_errs), 1);
	});
});

// The object guard used to be 43 copies inside the resource modules; it is one check in
// _validate_with_schema now, so it is tested once, here, where it lives. The module-level
// copies of this assertion in firewall_rules/nat/forwardings went away with them.
t.describe('handler object guard', () => {
	t.it('answers 422 invalid_type for a body that is not an object', () => {
		for (let body in [ "a string", 42, [ "an", "array" ] ]) {
			let r = rules.create(with_zones(), ctx(), body);
			t.assert_equal(r.status, 422);
			t.assert_equal(r.body.errors[0].code, "invalid_type");
			t.assert_equal(r.body.errors[0].message, "body must be a JSON object");
		}
	});

	// A PATCH body that is not an object used to merge into the read view and answer 200
	// having written nothing, so a malformed request looked like a successful no-op.
	t.it('answers 422 for a PATCH body that is not an object', () => {
		for (let body in [ "a string", 42, [ "an", "array" ] ]) {
			let c = with_zones();
			c._state.uci.firewall.r_patchguard = {
				'.type': 'rule', '.anonymous': false,
				target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
			};
			let r = rules.patch(c, ctx(), 'r_patchguard', body);
			t.assert_equal(r.status, 422);
			t.assert_equal(r.body.errors[0].code, "invalid_type");
			t.assert_equal(r.body.errors[0].message, "body must be a JSON object");
			// The rejection has to happen before the write, not after it.
			t.assert_equal(c._state.uci.firewall.r_patchguard.target, 'ACCEPT');
		}
	});

	// The array case above must not catch JSON Patch, whose body is an array of ops.
	t.it('still accepts a JSON Patch array body', () => {
		let c = with_zones();
		c._state.uci.firewall.r_jp = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
		};
		let jctx = ctx();
		jctx.json_patch = true;
		let r = rules.patch(c, jctx, 'r_jp',
		                    [ { op: "replace", path: "/target", value: "REJECT" } ]);
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.target, 'REJECT');
	});

	// Both an absent body and a literal `null` reach the merge as null and stay a no-op.
	// Worth pinning now that the shapes either side of them are rejected.
	t.it('leaves an empty PATCH body a no-op rather than a 422', () => {
		let c = with_zones();
		c._state.uci.firewall.r_guard = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
		};
		let r = rules.patch(c, ctx(), 'r_guard', null);
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.target, 'ACCEPT');
		t.assert_equal(r.body.match.src_zone, 'wan');
	});

	t.it('rejects a boolean, which is neither an object nor an absent body', () => {
		let c = with_zones();
		c._state.uci.firewall.r_bool = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
		};
		let r = rules.patch(c, ctx(), 'r_bool', true);
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].code, "invalid_type");
	});
});

t.describe('handler.replace', () => {
	function with_existing() {
		let c = with_zones();
		c._state.uci.firewall.r_existing = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
		};
		c._state.uci.firewall.cfg_anon = {
			'.type': 'rule', '.anonymous': true,
			target: 'DROP', src: 'wan',
		};
		return c;
	}

	t.it('returns 404 for unknown id', () => {
		let c = with_existing();
		let r = rules.replace(c, ctx(), 'r_nope', { target: 'DROP', match: { src_zone: 'wan' } });
		t.assert_equal(r.status, 404);
	});

	t.it('returns 409 unmanaged_resource for anonymous sections', () => {
		let c = with_existing();
		let r = rules.replace(c, ctx(), 'cfg_anon', { target: 'DROP', match: { src_zone: 'wan' } });
		t.assert_equal(r.status, 409);
		t.assert_equal(r.body.code, 'unmanaged_resource');
	});

	t.it('returns 422 on validation failure', () => {
		let c = with_existing();
		let r = rules.replace(c, ctx(), 'r_existing', { target: 'BOGUS', match: { src_zone: 'wan' } });
		t.assert_equal(r.status, 422);
	});

	t.it('replaces options and drops absent ones', () => {
		let c = with_existing();
		let r = rules.replace(c, ctx(), 'r_existing', {
			target: 'DROP', match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.target, 'DROP');
		t.assert_equal(r.body.match.dest_port, null);
		t.assert_equal(r.body.match.proto, null);
	});

	t.it('normalizes away unmodeled uci options (PUT = full replace, uapi owns the section)', () => {
		let c = with_existing();
		c._state.uci.firewall.r_existing.icmp_type = ['echo-request'];
		let r = rules.replace(c, ctx(), 'r_existing', {
			target: 'DROP', match: { src_zone: 'wan' },
		});
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.icmp_type, null);
	});
});

t.describe('handler error merge', () => {
	function rules_with(hooks) {
		return handler.make({ ...rules_mod, ...hooks }, {
			tx: {
				acquire: function() { return {}; },
				release: function() {},
				reload: function() { return null; },
				check_services: function() { return null; },
			},
		});
	}
	let body = { target: 'DROP', match: { src_zone: 'wan' } };

	t.it('reports one error per field and code of validate()', () => {
		let h = rules_with({ validate: () => [
			{ field: 'target', code: 'invalid_format', message: 'a' },
			{ field: 'target', code: 'invalid_format', message: 'b' },
		] });
		t.assert_equal(length(h.create(with_zones(), ctx(), body).body.errors), 1);
	});

	t.it('reports every validate_new() rule on one field', () => {
		let h = rules_with({ validate_new: () => [
			{ field: 'target', code: 'invalid_format', message: 'a' },
			{ field: 'target', code: 'invalid_format', message: 'b', live: false },
		] });
		let errs = h.create(with_zones(), ctx(), body).body.errors;
		t.assert_deep_equal(map(errs, (e) => e.message), [ 'a', 'b' ]);
		t.assert_equal(errs[1].live, null);
	});

	// A refusal of the request schema reads it, to pass a value that it holds, so this is a validate() error.
	t.it('PUT reports a validation error before it reads the stored section', () => {
		let c = with_zones();
		c._state.uci.firewall.r_existing = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT' };
		let h = rules_with({ fromUci: () => die('unreadable') });
		t.assert_equal(h.replace(c, ctx(), 'r_existing', { ...body, match: { src_zone: 'nowhere' } }).status, 422);
	});

	// wireless/interfaces reads its runtime state with three ubus calls, inside the lock.
	t.it('PUT reads the stored section once for validate_new() and the rest of the write', () => {
		let c = with_zones();
		c._state.uci.firewall.r_existing = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' };
		let reads = 0;
		let h = rules_with({ validate_new: () => [],
		                     fromUci: (s, conn) => { if (conn != null) reads++; return rules_mod.fromUci(s, conn); } });
		t.assert_equal(h.replace(c, ctx(), 'r_existing', body).status, 200);
		// The second read builds the response from what the write stored. The projection of the
		// defaults reads with no connection, so it makes no ubus call.
		t.assert_equal(reads, 2);
	});
});

// A write-only field is carried from uci into a PUT, and uci can hold it in a shape the schema
// does not declare, such as an option where the schema says list. The caller cannot see the
// value, so a schema error on it refused every write of the section.
t.describe('handler schema check of a carried secret', () => {
	let secret_rules = handler.make({
		...rules_mod,
		schema_properties: { ...rules_mod.schema_properties,
		                     secret: { type: "array", items: { type: "string" }, writeOnly: true } },
		toUci: (j) => ({ ...rules_mod.toUci(j), ...((j.secret != null) ? { secret: j.secret } : {}) }),
	}, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	function stored() {
		let c = with_zones();
		c._state.uci.firewall.r_existing = { '.type': 'rule', '.anonymous': false,
		                                     target: 'ACCEPT', src: 'wan', secret: 'one' };
		return c;
	}

	t.it('a PUT of the read keeps a secret that uci holds as an option', () => {
		let c = stored();
		let r = secret_rules.replace(c, ctx(), 'r_existing', { target: 'DROP', match: { src_zone: 'wan' } });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.secret, 'one');
	});

	t.it('a JSON Patch keeps it too', () => {
		let c = stored();
		let r = secret_rules.patch(c, { ...ctx(), json_patch: true }, 'r_existing',
		                           [ { op: "replace", path: "/target", value: "DROP" } ]);
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.secret, 'one');
	});

	t.it('a merge PATCH keeps it too', () => {
		let c = stored();
		t.assert_equal(secret_rules.patch(c, ctx(), 'r_existing', { target: 'DROP' }).status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.secret, 'one');
	});

	t.it('the sweep does not report it', () => {
		t.assert_deep_equal(secret_rules.sweep(stored()), []);
	});

	t.it('a secret that the caller sends is still checked', () => {
		let r = secret_rules.replace(stored(), ctx(), 'r_existing',
		                             { target: 'DROP', match: { src_zone: 'wan' }, secret: 'two' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'secret');
		t.assert_equal(r.body.errors[0].code, 'invalid_type');
	});
});

// The schema judges the section that a write leaves, as the sweep judges the read, so a stored
// value that the sweep lists blocks every write until one replaces it.
t.describe('handler schema check of a stored value', () => {
	function stored(extra) {
		let c = with_zones();
		c._state.uci.firewall.r_existing = { '.type': 'rule', '.anonymous': false,
		                                     target: 'ACCEPT', src: 'wan', ...extra };
		return c;
	}
	let jp = { ...ctx(), json_patch: true };
	let fields = (r) => map(r.body.errors ?? [], (e) => [ e.field, e.code ]);

	// LuCI's uciname takes a leading digit, and the create checks the name uapi gives.
	t.it('does not judge the name of a stored section by the id pattern', () => {
		let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let world = () => ubus.stub({ uci: { network: {
			'4g': { '.type': 'interface', '.anonymous': false, proto: 'dhcp', device: 'wwan0' },
		} } });
		t.assert_deep_equal(ifaces.sweep(world()), []);
		let c = world();
		t.assert_equal(ifaces.patch(c, ctx(), '4g', { metric: 10 }).status, 200);
		t.assert_equal(c._state.uci.network['4g'].metric, '10');
		t.assert_equal(ifaces.patch(world(), jp, '4g', [ { op: 'add', path: '/metric', value: 10 } ]).status, 200);
		let read = ifaces.get_one(world(), ctx(), '4g').body;
		t.assert_equal(ifaces.replace(world(), ctx(), '4g', read).status, 200);
		t.assert_deep_equal(fields(ifaces.create(world(), ctx(), { id: '5g', proto: 'dhcp' })), [ [ 'id', 'invalid_format' ] ]);
	});

	t.it('refuses every write while the section holds a value outside the schema', () => {
		let c = stored({ target: 'BOGUS' });
		t.assert_deep_equal(map(rules.sweep(c)[0].errors, (e) => [ e.field, e.code ]), [ [ 'target', 'not_in_enum' ] ]);
		t.assert_deep_equal(fields(rules.patch(c, ctx(), 'r_existing', { name: 'x' })), [ [ 'target', 'not_in_enum' ] ]);
		t.assert_deep_equal(fields(rules.patch(c, jp, 'r_existing', [ { op: 'replace', path: '/name', value: 'x' } ])),
		                    [ [ 'target', 'not_in_enum' ] ]);
		t.assert_equal(rules.patch(c, ctx(), 'r_existing', null).status, 422);
		t.assert_equal(c._state.uci.firewall.r_existing.name, null);
		t.assert_equal(rules.patch(c, ctx(), 'r_existing', { target: 'DROP' }).status, 200);
		t.assert_deep_equal(rules.sweep(c), []);
	});

	t.it('refuses every write while the section holds a newline', () => {
		let c = stored({ name: 'a\nb' });
		let r = rules.patch(c, ctx(), 'r_existing', { target: 'DROP' });
		t.assert_deep_equal(fields(r), [ [ 'name', 'invalid_format' ] ]);
		t.assert_equal(r.body.errors[0].message, 'must not contain a newline or carriage return');
		t.assert_equal(c._state.uci.firewall.r_existing.target, 'ACCEPT');
		t.assert_equal(rules.patch(c, jp, 'r_existing', [ { op: 'remove', path: '/name' } ]).status, 200);
	});

	t.it('gives the newline refusal up for a validate_new() error on the same field and code', () => {
		let h = handler.make({ ...rules_mod, validate_new: (b) =>
			(index(b.name ?? '', '\n') >= 0) ? [ { field: 'name', code: 'invalid_format', message: 'daemon', live: false } ] : [],
		}, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let c = stored({ name: 'a\nb' });
		t.assert_deep_equal(map(h.patch(c, ctx(), 'r_existing', { target: 'DROP' }).body.errors, (e) => e.message), [ 'daemon' ]);
		t.assert_deep_equal(map(h.sweep(c)[0].errors, (e) => [ e.message, e.live ]), [ [ 'daemon', false ] ]);
	});
});

t.describe('handler.patch', () => {
	function with_existing() {
		let c = with_zones();
		c._state.uci.firewall.r_existing = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan', dest_port: ['22'], proto: ['tcp'],
		};
		return c;
	}

	t.it('updates only the supplied fields', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.target, 'REJECT');
		t.assert_equal(r.body.match.src_zone, 'wan');
		t.assert_deep_equal(r.body.match.dest_port, ['22']);
	});

	t.it('merges nested match fields rather than replacing', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { match: { dest_port: ['80'] } });
		t.assert_equal(r.status, 200);
		t.assert_deep_equal(r.body.match.dest_port, ['80']);
		t.assert_equal(r.body.match.src_zone, 'wan');
	});

	t.it('returns 404 for unknown id', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_nope', { target: 'DROP' });
		t.assert_equal(r.status, 404);
	});

	// Dropping an undeclared field in silence made a request that named the wrong thing answer
	// 200 and write nothing. `dest_port` is the live example: it belongs under `match`, and at
	// the top level it looked like a successful write.
	t.it('refuses a field the resource does not declare', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { dest_port: ['9999'] });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'dest_port');
		t.assert_equal(r.body.errors[0].code, 'unknown_field');
		t.assert_deep_equal(c._state.uci.firewall.r_existing.dest_port, ['22']);
	});

	t.it('names the path of an undeclared field inside a nested object', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { match: { nope: 1 } });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'match.nope');
	});

	// Every IaC apply is a read-modify-write, and the response carries three fields no request
	// schema declares. Rejecting them would turn the round trip into a 422.
	t.it('tolerates the response-only fields a round trip sends back', () => {
		let c = with_existing();
		let read = rules.get_one(c, ctx(), 'r_existing');
		let r = rules.replace(c, ctx(), 'r_existing', read.body);
		t.assert_equal(r.status, 200);
	});

	// Every spelling fw4's parse_bool accepts has to survive a PATCH of some other field.
	// diff_apply_patch used to set every key toUci emitted, so `enabled 'on'` came back as
	// '1': uapi correcting bytes it was not asked to touch. Asserted on the raw uci value,
	// because the read view normalizes and would agree either way.
	t.it('leaves an untouched boolean at the spelling the operator wrote', () => {
		for (let spelling in [ 'on', 'yes', 'true', '1' ]) {
			let c = with_existing();
			c._state.uci.firewall.r_existing.enabled = spelling;
			let r = rules.patch(c, ctx(), 'r_existing', { name: 'renamed' });
			t.assert_equal(r.status, 200);
			t.assert_equal(c._state.uci.firewall.r_existing.enabled, spelling);
			t.assert_true(r.body.enabled);
		}
	});

	// A PATCH used to write every modeled key toUci emitted, defaults included, so touching one
	// field added `enabled '1'` to a section that never had it. Materialising a default pins it:
	// the section stops following any later change to that default, while an untouched one still
	// does. Asserted on raw uci, since the read view reports the default either way.
	t.it('does not materialise a default for a field the patch never named', () => {
		let c = with_existing();
		t.assert_equal(c._state.uci.firewall.r_existing.enabled, null);
		let r = rules.patch(c, ctx(), 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.target, 'REJECT');
		t.assert_equal(c._state.uci.firewall.r_existing.enabled, null);
		t.assert_true(r.body.enabled);
	});

	t.it('does not materialise a default that exists only under the proto of the section', () => {
		let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let c = ubus.stub({ uci: { network: {
			wg1: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
			       private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=', addresses: [ '10.9.0.1/24' ] },
			henet: { '.type': 'interface', '.anonymous': false, proto: '6in4', peeraddr: '192.0.2.1' },
		} } });
		for (let id in [ 'wg1', 'henet' ]) {
			t.assert_equal(ifaces.patch(c, ctx(), id, { mtu: 1400 }).status, 200);
			t.assert_equal(c._state.uci.network[id].mtu, '1400');
			t.assert_equal(c._state.uci.network[id].nohostroute, null, id);
		}
	});

	t.it('still writes a defaulted field the patch does name', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { enabled: false });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.enabled, '0');
		t.assert_false(r.body.enabled);
	});

	t.it('still writes a boolean the patch actually moves', () => {
		let c = with_existing();
		c._state.uci.firewall.r_existing.enabled = 'on';
		let r = rules.patch(c, ctx(), 'r_existing', { enabled: false });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_existing.enabled, '0');
		t.assert_false(r.body.enabled);
	});

	t.it('accepts body.id that echoes the URL path id (idempotent GET-modify-PATCH cycle)', () => {
		// A client that does GET, mutates, PATCH back to the same URL will
		// often forward the `id` field verbatim. Framework treats it as a
		// harmless extra (firewall.rules has no `id` in schema_properties,
		// so check_schema_types ignores it).
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { id: 'r_existing', target: 'REJECT' });
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.id, 'r_existing');
		t.assert_equal(r.body.target, 'REJECT');
	});

	t.it('preserves uci options the resource does not model (PATCH is partial)', () => {
		// icmp_type and limit are real stock firewall-rule options uapi does
		// not model. A partial PATCH must not delete them (RFC-7396 merge).
		let c = with_existing();
		c._state.uci.firewall.r_existing.icmp_type = ['echo-request'];
		c._state.uci.firewall.r_existing.limit = '1000/sec';
		let r = rules.patch(c, ctx(), 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
		t.assert_deep_equal(c._state.uci.firewall.r_existing.icmp_type, ['echo-request']);
		t.assert_equal(c._state.uci.firewall.r_existing.limit, '1000/sec');
	});

	t.it('still deletes a modeled field the patch clears (footprint delete)', () => {
		let c = with_existing();
		let r = rules.patch(c, ctx(), 'r_existing', { match: { dest_port: [] } });
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.match.dest_port, null);
		t.assert_equal(c._state.uci.firewall.r_existing.dest_port, null);
	});
});

t.describe('handler.replace write-only secret carry-forward', () => {
	let wiface_mod = loadfile('src/resources/wireless.interfaces.uc')();
	let wiface = handler.make(wiface_mod, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	function seeded() {
		return ubus.stub({ uci: { wireless: {
			w1: { '.type': 'wifi-iface', '.anonymous': false,
			      device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'secretpw' },
		} } });
	}

	// The read view hides the key, so a client cannot send it back. PUT is
	// full-replace, and validate requires a key for psk2, so before the
	// carry-forward this was a 422 with no way to write the section at all.
	t.it('PUT of the masked read view succeeds and keeps the key', () => {
		let c = seeded();
		let r = wiface.replace(c, ctx(), 'w1',
			{ device: 'radio0', ssid: 'home2', encryption: 'psk2' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.ssid, 'home2');
		t.assert_equal(c._state.uci.wireless.w1.key, 'secretpw');
	});

	t.it('PUT that supplies a new key still replaces it', () => {
		let c = seeded();
		let r = wiface.replace(c, ctx(), 'w1',
			{ device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'newsecret' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.key, 'newsecret');
	});

	// An IaC client that emits null for every unset optional attribute must not
	// destroy a working key, so null means keep, exactly as omission does.
	t.it('PUT with an explicit null keeps the key rather than clearing it', () => {
		let c = seeded();
		let r = wiface.replace(c, ctx(), 'w1',
			{ device: 'radio0', ssid: 'home', encryption: 'psk2', key: null });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.key, 'secretpw');
	});

	t.it('still reports validation before not_found on an unknown id', () => {
		let c = seeded();
		let r = wiface.replace(c, ctx(), 'nope', { ssid: 'x', encryption: 'psk2' });
		t.assert_equal(r.status, 422);
	});
});

t.describe('handler.patch JSON Patch write-only secret carry-forward', () => {
	let wiface_mod = loadfile('src/resources/wireless.interfaces.uc')();
	let wiface = handler.make(wiface_mod, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	function jctx() { return { request_id: "01hx0000000000000000000000", json_patch: true }; }
	function seeded() {
		return ubus.stub({ uci: { wireless: {
			w1: { '.type': 'wifi-iface', '.anonymous': false,
			      device: 'radio0', ssid: 'home', encryption: 'psk2', key: 'secretpw' },
		} } });
	}

	t.it('a JSON Patch that does not touch the masked key preserves it (no spurious key-required 422)', () => {
		let c = seeded();
		let r = wiface.patch(c, jctx(), 'w1', [ { op: 'replace', path: '/ssid', value: 'home2' } ]);
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.ssid, 'home2');
		t.assert_equal(c._state.uci.wireless.w1.key, 'secretpw');
	});

	t.it('a JSON Patch that sets a new key is not clobbered by carry-forward', () => {
		let c = seeded();
		let r = wiface.patch(c, jctx(), 'w1', [ { op: 'add', path: '/key', value: 'newsecret' } ]);
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.wireless.w1.key, 'newsecret');
	});
});

t.describe('handler.adopt', () => {
	function with_anon() {
		let c = with_zones();
		c._state.uci.firewall.cfg_anon = {
			'.type': 'rule', '.anonymous': true,
			target: 'DROP', src: 'wan', dest_port: ['22'],
		};
		c._state.uci.firewall.r_named = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'lan',
		};
		return c;
	}

	t.it('returns 404 for unknown id', () => {
		let c = with_anon();
		let r = rules.adopt(c, ctx(), 'cfg_nope');
		t.assert_equal(r.status, 404);
	});

	t.it('is idempotent on already-named sections (keeps the name, 200)', () => {
		// 2.2.0 behavior change: adopt no longer 409s on a named section.
		// The previous rename-to-ULID would have broken uci cross-refs
		// where other sections reference this one by name (e.g. a default
		// `lan` zone referenced as firewall.rules.src_zone = "lan").
		let c = with_anon();
		let r = rules.adopt(c, ctx(), 'r_named');
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.id, 'r_named');
		t.assert_true(r.body.managed);
		t.assert_equal(r.body.target, 'ACCEPT');
	});

	t.it('named-section adopt does NOT trigger a reload', () => {
		// Regression guard for the S1 review finding: the previous
		// transactional path called reload() unconditionally on success,
		// so N adopts during a Terraform import fired N firewall reloads
		// with brief visible glitches each. Named adopt now short-circuits
		// before the transaction.
		let c = with_anon();
		let before = length(reload_calls);
		rules.adopt(c, ctx(), 'r_named');
		t.assert_equal(length(reload_calls), before);
	});

	t.it('renames the anonymous section to a ULID id and flips managed=true', () => {
		let c = with_anon();
		let r = rules.adopt(c, ctx(), 'cfg_anon');
		t.assert_equal(r.status, 200);
		t.assert_match(r.body.id, /^r_[0-9a-z]{26}$/);
		t.assert_true(r.body.managed);
		t.assert_equal(r.body.target, 'DROP');
		t.assert_equal(c._state.uci.firewall.cfg_anon, null);
	});
});

t.describe('handler.remove', () => {
	function with_existing() {
		let c = with_zones();
		c._state.uci.firewall.r_existing = {
			'.type': 'rule', '.anonymous': false,
			target: 'ACCEPT', src: 'wan',
		};
		c._state.uci.firewall.cfg_anon = {
			'.type': 'rule', '.anonymous': true,
			target: 'DROP', src: 'wan',
		};
		return c;
	}

	t.it('returns 204 with no body on success', () => {
		let c = with_existing();
		let r = rules.remove(c, ctx(), 'r_existing');
		t.assert_equal(r.status, 204);
		t.assert_equal(r.body, null);
		t.assert_equal(c._state.uci.firewall.r_existing, null);
	});

	t.it('returns 404 for unknown id', () => {
		let c = with_existing();
		let r = rules.remove(c, ctx(), 'r_nope');
		t.assert_equal(r.status, 404);
	});

	t.it('returns 409 unmanaged_resource for anonymous sections', () => {
		let c = with_existing();
		let r = rules.remove(c, ctx(), 'cfg_anon');
		t.assert_equal(r.status, 409);
		t.assert_equal(r.body.code, 'unmanaged_resource');
	});
});

t.describe('handler.translate_tx', () => {
	t.it('passes through ok responses with the body', () => {
		let r = handler.translate_tx(ctx(), { ok: true, body: { hello: "world" } });
		t.assert_equal(r.status, 200);
		t.assert_deep_equal(r.body, { hello: "world" });
	});

	t.it('maps locked to 423 with Retry-After', () => {
		let r = handler.translate_tx(ctx(), { ok: false, kind: "locked" });
		t.assert_equal(r.status, 423);
		t.assert_equal(r.headers["Retry-After"], "1");
	});

	t.it('maps reload_failed_restored to 500 with reload_error', () => {
		let r = handler.translate_tx(ctx(), {
			ok: false, kind: "reload_failed_restored", reload_error: "fw4: bad",
		});
		t.assert_equal(r.status, 500);
		t.assert_equal(r.body.code, "reload_failed_restored");
		t.assert_equal(r.body.reload_error, "fw4: bad");
	});

	t.it('maps reload_failed_unrecovered to 500 with both errors', () => {
		let r = handler.translate_tx(ctx(), {
			ok: false, kind: "reload_failed_unrecovered",
			reload_error: "fw4: bad", restore_error: "uci EIO",
		});
		t.assert_equal(r.status, 500);
		t.assert_equal(r.body.restore_error, "uci EIO");
	});

	t.it('maps unknown kind to internal_error', () => {
		let r = handler.translate_tx(ctx(), { ok: false, kind: "weird" });
		t.assert_equal(r.status, 500);
		t.assert_equal(r.body.code, "internal_error");
	});
});

t.describe('handler ETags / If-Match', () => {
	function with_rules() {
		return ubus.stub({
			uci: {
				firewall: {
					z_lan: { '.type': 'zone', name: 'lan' },
					z_wan: { '.type': 'zone', name: 'wan' },
					r_existing: { '.type': 'rule', '.anonymous': false,
					              target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
				},
			},
		});
	}

	t.it('GET attaches an ETag header on the resource response', () => {
		let c = with_rules();
		let r = rules.get_one(c, ctx(), 'r_existing');
		t.assert_equal(r.status, 200);
		t.assert_true(r.headers.ETag != null);
		t.assert_true(length(r.headers.ETag) > 0);
	});

	t.it('two reads of the same state produce the same ETag', () => {
		let c = with_rules();
		let a = rules.get_one(c, ctx(), 'r_existing');
		let b = rules.get_one(c, ctx(), 'r_existing');
		t.assert_equal(a.headers.ETag, b.headers.ETag);
	});

	t.it('PUT without If-Match works (opt-in concurrency)', () => {
		let c = with_rules();
		let r = rules.replace(c, ctx(), 'r_existing', {
			target: 'DROP',
			match: { src_zone: 'wan', proto: ['tcp'] },
		});
		t.assert_equal(r.status, 200);
	});

	t.it('PUT with current If-Match succeeds and returns the new ETag', () => {
		let c = with_rules();
		let getr = rules.get_one(c, ctx(), 'r_existing');
		let etag = getr.headers.ETag;
		let ctx_with = { request_id: "01hx000000000000000000ifma", if_match: etag };
		let r = rules.replace(c, ctx_with, 'r_existing', {
			target: 'DROP',
			match: { src_zone: 'wan', proto: ['tcp'] },
		});
		t.assert_equal(r.status, 200);
		t.assert_true(r.headers.ETag != null);
		t.assert_true(r.headers.ETag != etag);
	});

	t.it('PUT with stale If-Match returns 412 precondition_failed', () => {
		let c = with_rules();
		let ctx_stale = { request_id: "01hx000000000000000000ifst", if_match: "\"deadbeef0000\"" };
		let r = rules.replace(c, ctx_stale, 'r_existing', {
			target: 'DROP',
			match: { src_zone: 'wan', proto: ['tcp'] },
		});
		t.assert_equal(r.status, 412);
		t.assert_equal(r.body.code, "precondition_failed");
	});

	t.it('PATCH with stale If-Match returns 412', () => {
		let c = with_rules();
		let ctx_stale = { request_id: "01hx000000000000000000ifsp", if_match: "\"00000000abcd\"" };
		let r = rules.patch(c, ctx_stale, 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 412);
		t.assert_equal(r.body.code, "precondition_failed");
	});

	t.it('PATCH with a stale If-Match header and no ?if_match= returns 412', () => {
		let c = with_rules();
		let env = { headers: { 'if-match': '"00000000abcd"' } };
		let r = rules.patch(c, errors.request_context(env, {}), 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 412);
		t.assert_equal(c._state.uci.firewall.r_existing.target, 'ACCEPT');
	});

	t.it('PATCH with current If-Match (W/ weak prefix tolerated) succeeds', () => {
		let c = with_rules();
		let getr = rules.get_one(c, ctx(), 'r_existing');
		let weak = "W/" + getr.headers.ETag;
		let ctx_weak = { request_id: "01hx000000000000000000ifwk", if_match: weak };
		let r = rules.patch(c, ctx_weak, 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
	});

	t.it('If-Match: * succeeds against any existing resource', () => {
		let c = with_rules();
		let ctx_star = { request_id: "01hx000000000000000000ifst", if_match: "*" };
		let r = rules.patch(c, ctx_star, 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
	});
});

t.describe('handler ETag regressions', () => {
	function res_with_runtime() {
		return {
			package: "firewall",
			type: "rule",
			reload: ["firewall"],
			fromUci: function(s, conn) {
				return {
					id: s['.name'],
					managed: !s['.anonymous'],
					target: s.target ?? null,
					src: s.src ?? null,
					// Derived from the section so the test can move it. A constant here
					// made the case below pass whether or not compute_etag stripped the
					// block, which is how the strip survived with no coverage at all.
					runtime: { drift: s._drift ?? 0 },
				};
			},
			toUci: function(j) {
				let o = {};
				if (j.target != null) o.target = j.target;
				if (j.src != null) o.src = j.src;
				return o;
			},
			validate: function() { return []; },
		};
	}

	t.it('compute_etag ignores the runtime block', () => {
		let h = handler.make(res_with_runtime(), {
			tx: { acquire: function() { return {}; },
			      release: function() {},
			      reload: function() { return null; },
			      check_services: function() { return null; } } });
		let c = ubus.stub({ uci: { firewall: {
			r1: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' },
		}}});
		let a = h.get_one(c, ctx(), 'r1');
		// Moves `runtime` without touching any hashed field: live ubus state drifts
		// second to second on an unchanged section, and hashing it would 412 every
		// If-Match round-trip.
		c._state.uci.firewall.r1._drift = 1;
		let b = h.get_one(c, ctx(), 'r1');
		t.assert_true(a.body.runtime.drift != b.body.runtime.drift);
		t.assert_equal(a.headers.ETag, b.headers.ETag);
	});

	// Regression for the v2.0.0 ETag-pollution bug. ETags must be a function
	// of THIS resource's body only; mutating a sibling in the same uci package
	// must not shift the ETag. The fixture declares depends_on so the test is
	// load-bearing: under the v2.0.0 _deps_hash code path it would have walked
	// every section of the depended-on type and re-hashed the package, so the
	// assertion below would have failed. With depends_on stripped from the
	// resource contract, the field is silently ignored and ETags stay stable.
	t.it('ETag is stable across unrelated sibling section churn', () => {
		let res = res_with_runtime();
		res.depends_on = ["firewall:rule", "firewall:zone"];
		let h = handler.make(res, {
			tx: { acquire: function() { return {}; },
			      release: function() {},
			      reload: function() { return null; },
			      check_services: function() { return null; } } });
		let c = ubus.stub({ uci: { firewall: {
			r1: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' },
		}}});
		let initial = h.get_one(c, ctx(), 'r1').headers.ETag;

		c._state.uci.firewall.r2 = { '.type': 'rule', '.anonymous': false,
		                              target: 'REJECT', src: 'lan' };
		let after_add = h.get_one(c, ctx(), 'r1').headers.ETag;
		t.assert_equal(initial, after_add);

		// Add an unrelated section of a different (depended-on) type.
		c._state.uci.firewall.z1 = { '.type': 'zone', '.anonymous': false, name: 'lan' };
		let after_other_type = h.get_one(c, ctx(), 'r1').headers.ETag;
		t.assert_equal(initial, after_other_type);

		delete c._state.uci.firewall.r2;
		delete c._state.uci.firewall.z1;
		let after_delete = h.get_one(c, ctx(), 'r1').headers.ETag;
		t.assert_equal(initial, after_delete);
	});

	t.it('DELETE with stale If-Match returns 412 and does NOT delete', () => {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			z_wan: { '.type': 'zone', name: 'wan' },
			r_existing: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
		}}});
		let ctx_stale = { request_id: "01hxdelmismatch", if_match: "\"deadbeef0000\"" };
		let r = rules.remove(c, ctx_stale, 'r_existing');
		t.assert_equal(r.status, 412);
		let get_after = rules.get_one(c, ctx(), 'r_existing');
		t.assert_equal(get_after.status, 200);
	});

	t.it('DELETE with current If-Match succeeds', () => {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			z_wan: { '.type': 'zone', name: 'wan' },
			r_existing: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
		}}});
		let getr = rules.get_one(c, ctx(), 'r_existing');
		let ctx_ok = { request_id: "01hxdelok", if_match: getr.headers.ETag };
		let r = rules.remove(c, ctx_ok, 'r_existing');
		t.assert_equal(r.status, 204);
	});

	t.it('parse_if_match handles multi-value list (any-of-N matches)', () => {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			z_wan: { '.type': 'zone', name: 'wan' },
			r_existing: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
		}}});
		let getr = rules.get_one(c, ctx(), 'r_existing');
		let real = getr.headers.ETag;
		let mixed = "\"deadbeef0000\", " + real + ", \"0000abcdef00\"";
		let ctx_multi = { request_id: "01hxifmulti", if_match: mixed };
		let r = rules.patch(c, ctx_multi, 'r_existing', { target: 'REJECT' });
		t.assert_equal(r.status, 200);
	});

	t.it('parse_if_match: empty-quoted "" does not match anything', () => {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			z_wan: { '.type': 'zone', name: 'wan' },
			r_existing: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
		}}});
		let ctx_empty = { request_id: "01hxifempty", if_match: "\"\"" };
		let r = rules.patch(c, ctx_empty, 'r_existing', { target: 'REJECT' });
		// Empty-after-strip becomes "no If-Match" per the parser; that means
		// the patch proceeds normally (not a 412). Important: it does NOT
		// match anything, so don't silently allow with the wrong ETag.
		t.assert_equal(r.status, 200);
	});
});

t.describe('handler schema-type check (silent-drop guard)', () => {
	t.it('POST with array field passed as string -> 422 invalid_type', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: "ACCEPT",
			match: { src_zone: "wan", proto: ["tcp"], dest_port: "55555" },
		});
		t.assert_equal(r.status, 422);
		let errs = r.body.errors;
		let hit = null;
		for (let e in errs)
			if (e.field == "match.dest_port") hit = e;
		t.assert_true(hit != null);
		t.assert_equal(hit.code, "invalid_type");
		t.assert_true(match(hit.message, /must be array/) != null);
	});

	t.it('POST with array field correctly typed succeeds', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: "ACCEPT",
			match: { src_zone: "wan", proto: ["tcp"], dest_port: ["55555"] },
		});
		t.assert_equal(r.status, 200);
		t.assert_deep_equal(r.body.match.dest_port, ["55555"]);
	});

	t.it('POST with nested-object passed as string -> 422 invalid_type for the parent', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: "ACCEPT",
			match: "wan",
		});
		t.assert_equal(r.status, 422);
		let errs = r.body.errors;
		let hit = null;
		for (let e in errs)
			if (e.field == "match" && e.code == "invalid_type") hit = e;
		t.assert_true(hit != null);
	});

	t.it('PATCH carrying a wrong-typed array gets caught too', () => {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			z_wan: { '.type': 'zone', name: 'wan' },
			r_existing: { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan', proto: ['tcp'] },
		}}});
		let r = rules.patch(c, ctx(), 'r_existing', { match: { dest_port: "9999" } });
		t.assert_equal(r.status, 422);
		let errs = r.body.errors;
		let hit = null;
		for (let e in errs)
			if (e.field == "match.dest_port" && e.code == "invalid_type") hit = e;
		t.assert_true(hit != null);
	});

	t.it('schema check tolerates a null value for a typed field (treated as unset)', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: "ACCEPT",
			match: { src_zone: "wan", proto: null },
		});
		// Contract: null on a typed field means "unset", never invalid_type.
		// Holds regardless of whether resource.validate happens to 422 for
		// other reasons.
		if (r.body != null && r.body.errors != null) {
			for (let e in r.body.errors)
				if (e.field == "match.proto")
					t.assert_true(e.code != "invalid_type");
		}
	});

	t.it('match-as-string emits a SINGLE (field, code) error (no duplicate from resource.validate)', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), {
			target: "ACCEPT",
			match: "wan",
		});
		t.assert_equal(r.status, 422);
		let hits = 0;
		for (let e in r.body.errors)
			if (e.field == "match" && e.code == "invalid_type") hits++;
		t.assert_equal(hits, 1);
	});

	t.it('error message uses JSON Schema vocabulary (got integer, not got int)', () => {
		let c = with_zones();
		let r = rules.create(c, ctx(), { target: 42, match: { src_zone: "wan" } });
		t.assert_equal(r.status, 422);
		let hit = null;
		for (let e in r.body.errors)
			if (e.field == "target" && e.code == "invalid_type") hit = e;
		t.assert_true(hit != null);
		t.assert_true(match(hit.message, /got integer/) != null);
	});
});

// dropbear.instances declares port as integer while fromUci returns the uci
// string view of the underlying uci-native Port key. Regression sentinel:
// PATCH must not 422 on port when body didn't touch it.
let dropbear_mod = loadfile('src/resources/dropbear.instances.uc')();
let dropbear = handler.make(dropbear_mod, {
	tx: {
		acquire: function() { return {}; },
		release: function() {},
		reload: record_reload,
		check_services: function() { return null; },
	},
});

t.describe('handler schema-type check: PATCH does not re-validate uci-string fields', () => {
	t.it('PATCH on an unrelated field of dropbear.instances does not 422 on port', () => {
		let c = ubus.stub({ uci: { dropbear: {
			d_main: { '.type': 'dropbear', '.anonymous': false, Port: '22', RootLogin: '1' },
		}}});
		let r = dropbear.patch(c, ctx(), 'd_main', { root_login: false });
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.root_login, false);
		// port is the as_int-coerced view of uci's "22".
		t.assert_equal(r.body.port, 22);
	});

	t.it('PATCH still rejects a wrong-typed delta even when the merge would pass', () => {
		let c = ubus.stub({ uci: { dropbear: {
			d_main: { '.type': 'dropbear', '.anonymous': false, Port: '22' },
		}}});
		let r = dropbear.patch(c, ctx(), 'd_main', { port: 'not-a-number' });
		t.assert_equal(r.status, 422);
		let hit = null;
		for (let e in r.body.errors)
			if (e.field == 'port' && e.code == 'invalid_type') hit = e;
		t.assert_true(hit != null);
	});

	t.it('POST that supplies an integer for an integer-typed field still works', () => {
		let c = ubus.stub({ uci: { dropbear: {} } });
		let r = dropbear.create(c, ctx(), { port: 2222 });
		t.assert_equal(r.status, 200);
	});
});

// No shipped resource has a 3+ level schema today. This synthetic fixture
// pins the recursion contract so a future regression would surface here.
let deep_mod = {
	package: "deeptest",
	type: "deep",
	reload: [],
	fromUci: function(s) { return { id: s['.name'], managed: true }; },
	toUci: function() { return {}; },
	validate: function() { return []; },
	schema_properties: {
		a: { type: "object", properties: {
			b: { type: "object", properties: {
				c: { type: "object", properties: {
					leaf: { type: "string" },
				}},
			}},
		}},
	},
};
let deep = handler.make(deep_mod, {
	tx: {
		acquire: function() { return {}; },
		release: function() {},
		reload: record_reload,
		check_services: function() { return null; },
	},
});

let constraints_mod = {
	package: "constraintest",
	type: "row",
	reload: [],
	fromUci: function(s) { return { id: s['.name'], managed: true }; },
	toUci: function() { return {}; },
	validate: function() { return []; },
	schema_properties: {
		color:   { type: "string", enum: ["red", "green", "blue"] },
		port:    { type: "integer", minimum: 1, maximum: 65535 },
		ratio:   { type: "number", minimum: 0, maximum: 1 },
		slug:    { type: "string", pattern: "^[a-z0-9_]+$" },
		tags:    { type: "array", items: { type: "string", enum: ["a", "b", "c"] } },
		bounded_ints: { type: "array", items: { type: "integer", minimum: 0, maximum: 9 } },
	},
};
let constraints = handler.make(constraints_mod, {
	tx: {
		acquire: function() { return {}; },
		release: function() {},
		reload: record_reload,
		check_services: function() { return null; },
	},
});

t.describe('handler schema check: enum / min-max / pattern / items', () => {
	function err_for(r, field, code) {
		for (let e in r.body.errors)
			if (e.field == field && e.code == code) return e;
		return null;
	}

	t.it('enum violation -> not_in_enum', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { color: "purple" });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "color", "not_in_enum") != null);
	});

	t.it('integer below minimum -> out_of_range', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { port: 0 });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "port", "out_of_range") != null);
	});

	t.it('integer above maximum -> out_of_range', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { port: 70000 });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "port", "out_of_range") != null);
	});

	t.it('number type accepts doubles within bounds', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { ratio: 0.5 });
		t.assert_equal(r.status, 200);
	});

	t.it('pattern violation -> invalid_format', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { slug: "Has Spaces!" });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "slug", "invalid_format") != null);
	});

	t.it('pattern: a message replaces the regex, and a write pattern does not take the message of the read one', () => {
		let props = handler.request_properties({
			f: { type: "string", pattern: "^[^ ]*$", "x-uapi-pattern-message": "must not hold a space",
			     "x-uapi-write": { pattern: "^[a-z]*$" } },
			g: { type: "string", "x-uapi-write": { pattern: "^[a-z]*$", "x-uapi-pattern-message": "must be lowercase letters" } },
		});
		t.assert_deep_equal(map(handler.check_schema_types(props, { f: "A", g: "A" }), (e) => [ e.field, e.message ]),
		                    [ [ "f", "must match ^[a-z]*$" ], [ "g", "must be lowercase letters" ] ]);
	});

	t.it('items: wrong type per element with indexed path', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { tags: ["a", 2, "b"] });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "tags[1]", "invalid_type") != null);
	});

	t.it('items: enum check propagates to elements', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { tags: ["a", "x"] });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "tags[1]", "not_in_enum") != null);
	});

	t.it('items: min/max check propagates to elements', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), { bounded_ints: [3, 99, 1] });
		t.assert_equal(r.status, 422);
		t.assert_true(err_for(r, "bounded_ints[1]", "out_of_range") != null);
	});

	t.it('valid body across all constraints -> 200', () => {
		let c = ubus.stub({ uci: { constraintest: {} } });
		let r = constraints.create(c, ctx(), {
			color: "red", port: 80, ratio: 0.25, slug: "hello_world",
			tags: ["a", "b"], bounded_ints: [0, 5, 9],
		});
		t.assert_equal(r.status, 200);
	});
});

t.describe('handler schema-type check recurses past two levels', () => {
	t.it('leaf type error 3 levels deep surfaces with full dotted path', () => {
		let c = ubus.stub({ uci: { deeptest: {} } });
		let r = deep.create(c, ctx(), { a: { b: { c: { leaf: 42 } } } });
		t.assert_equal(r.status, 422);
		let hit = null;
		for (let e in r.body.errors)
			if (e.field == "a.b.c.leaf" && e.code == "invalid_type") hit = e;
		t.assert_true(hit != null);
	});

	t.it('mid-tree wrong-type stops recursion at that node', () => {
		let c = ubus.stub({ uci: { deeptest: {} } });
		let r = deep.create(c, ctx(), { a: { b: "should-be-object" } });
		t.assert_equal(r.status, 422);
		let hit = null;
		for (let e in r.body.errors)
			if (e.field == "a.b" && e.code == "invalid_type") hit = e;
		t.assert_true(hit != null);
		// And no spurious error for a.b.c.leaf since recursion bailed.
		for (let e in r.body.errors)
			t.assert_true(e.field != "a.b.c.leaf");
	});
});

let zones_mod = loadfile('src/resources/firewall.zones.uc')();
let zones = handler.make(zones_mod, {
	tx: {
		acquire: function() { return {}; },
		release: function() {},
		reload: record_reload,
		check_services: function() { return null; },
	},
});

t.describe('handler.create unique_field uniqueness', () => {
	t.it('rejects create whose unique_field value matches another same-type section', () => {
		let c = with_zones();
		let r = zones.create(c, ctx(), {
			id: 'z_lan_dup',
			name: 'lan',
			input: 'ACCEPT', output_policy: 'ACCEPT', forward: 'ACCEPT',
		});
		t.assert_equal(r.status, 422);
		let errs = filter(r.body.errors, function(e) { return e.field == "name" && e.code == "conflict"; });
		t.assert_equal(length(errs), 1);
		t.assert_true(index(errs[0].message, "z_lan") >= 0);
	});

	t.it('accepts create whose unique_field value does not collide', () => {
		let c = with_zones();
		let r = zones.create(c, ctx(), {
			id: 'z_dmz',
			name: 'dmz',
			input: 'ACCEPT', output_policy: 'ACCEPT', forward: 'ACCEPT',
		});
		t.assert_equal(r.status, 200);
	});

	t.it('skips the unique_field check when the field is absent (schema-required path handles it)', () => {
		let c = with_zones();
		let r = zones.create(c, ctx(), {
			id: 'z_noname',
			input: 'ACCEPT', output_policy: 'ACCEPT', forward: 'ACCEPT',
		});
		t.assert_equal(r.status, 422);
		let conflict_errs = filter(r.body.errors, function(e) { return e.field == "name" && e.code == "conflict"; });
		t.assert_equal(length(conflict_errs), 0);
	});

	t.it('PATCH that keeps the same unique_field value passes (ignore_section_id excludes self)', () => {
		let c = with_zones();
		let r = zones.patch(c, ctx(), 'z_lan', { input: 'REJECT' });
		t.assert_equal(r.status, 200);
	});

	t.it('PATCH that changes unique_field to a value held by another section is rejected', () => {
		let c = with_zones();
		let r = zones.patch(c, ctx(), 'z_lan', { name: 'wan' });
		t.assert_equal(r.status, 422);
		let errs = filter(r.body.errors, function(e) { return e.field == "name" && e.code == "conflict"; });
		t.assert_equal(length(errs), 1);
		t.assert_true(index(errs[0].message, "z_wan") >= 0);
	});

	t.it('PUT (replace) that keeps the same unique_field value passes', () => {
		let c = with_zones();
		let r = zones.replace(c, ctx(), 'z_lan', {
			name: 'lan',
			input: 'REJECT', output_policy: 'ACCEPT', forward: 'ACCEPT',
		});
		t.assert_equal(r.status, 200);
	});

	t.it('PUT (replace) that changes unique_field to a value held by another section is rejected', () => {
		let c = with_zones();
		let r = zones.replace(c, ctx(), 'z_lan', {
			name: 'wan',
			input: 'ACCEPT', output_policy: 'ACCEPT', forward: 'ACCEPT',
		});
		t.assert_equal(r.status, 422);
		let errs = filter(r.body.errors, function(e) { return e.field == "name" && e.code == "conflict"; });
		t.assert_equal(length(errs), 1);
	});
});


// The headers are the only way a client can tell a peer that reached the kernel
// from one that reached uci alone, so a write that skipped everything has to say
// so rather than looking identical to a write with no kernel path.
t.describe('handler kernel-apply headers', () => {
	let peers_mod = loadfile('src/resources/network.wireguard_peers.uc')();
	function peers_with(apply_fn) {
		return handler.make(peers_mod, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
				wg_apply: apply_fn,
			},
		});
	}
	function seeded() {
		return ubus.stub({ uci: { network: {
			wg0: { '.type': 'interface', '.anonymous': false, proto: 'wireguard' },
		} } });
	}
	const PK = 'QDOrIy8Zr31CrRFTGiUoVO0Ib3qSChv5U6gCqjiDrB4=';
	function body() {
		return { interface: 'wg0', public_key: PK, allowed_ips: ['10.0.0.2/32'] };
	}

	t.it('names the interface a peer write reached', () => {
		let h = peers_with(function(c, o, applied) { push(applied, "wg0"); return null; });
		let r = h.create(seeded(), ctx(), body());
		t.assert_equal(r.status, 200);
		t.assert_equal(r.headers["X-Kernel-Status"], "ok");
		t.assert_equal(r.headers["X-Kernel-Applied"], "wg0");
	});

	// A down tunnel: the peer is in uci and will be picked up by ifup, which is
	// correct, but the client must not read that as having reached the kernel.
	t.it('reports skipped without an applied list when the tunnel is down', () => {
		let h = peers_with(function(c, o, applied) { return null; });
		let r = h.create(seeded(), ctx(), body());
		t.assert_equal(r.status, 200);
		t.assert_equal(r.headers["X-Kernel-Status"], "skipped");
		t.assert_equal(r.headers["X-Kernel-Applied"], null);
	});

	// A batch can touch two tunnels with only one up. The header must name the
	// subset that landed rather than implying the whole write reached the kernel.
	t.it('lists only the applied subset when one of two tunnels is down', () => {
		let c = ubus.stub({ uci: { network: {
			wg0: { '.type': 'interface', '.anonymous': false, proto: 'wireguard' },
			wg1: { '.type': 'interface', '.anonymous': false, proto: 'wireguard' },
			p_old: { '.type': 'wireguard_wg1', '.anonymous': false,
			         public_key: PK, allowed_ips: ['10.0.0.9/32'] },
		} } });
		let h = peers_with(function(cc, o, applied) { push(applied, "wg0"); return null; });
		let r = h.create(c, ctx(), body());
		t.assert_equal(r.status, 200);
		t.assert_equal(r.headers["X-Kernel-Applied"], "wg0");
	});

	t.it('reports no_kernel for a resource with no kernel path', () => {
		let c = with_zones();
		c._state.uci.firewall.r_existing = {
			'.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan',
		};
		let r = rules.replace(c, ctx(), 'r_existing', { target: 'DROP', match: { src_zone: 'wan' } });
		t.assert_equal(r.status, 200);
		t.assert_equal(r.headers["X-Kernel-Status"], "no_kernel");
		t.assert_equal(r.headers["X-Kernel-Applied"], null);
	});
});

// network/interfaces refuses a field its proto does not take, but only when the request names
// it: the merged view of a proto switch still carries the old proto's fields.
t.describe('handler passes the request delta to validate()', () => {
	let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	function mctx() { return { request_id: "01hx000000000000000000delt" }; }
	function jctx() { return { request_id: "01hx000000000000000000delj", json_patch: true }; }
	function seeded() {
		return ubus.stub({ uci: { network: {
			lan2: { '.type': 'interface', '.anonymous': false, proto: 'static',
			        ipaddr: [ '10.1.0.1/24' ], netmask: '255.255.255.0', metric: '5' },
			wan2: { '.type': 'interface', '.anonymous': false, proto: 'dhcp',
			        private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=' },
		} } });
	}
	function codes(r, field) {
		return map(filter(r.body.errors ?? [], (e) => e.field == field), (e) => e.code);
	}

	t.it('a merge PATCH that switches proto passes, drops the old proto options and keeps the core ones', () => {
		let c = seeded();
		let r = ifaces.patch(c, mctx(), 'lan2', { proto: 'dhcp' });
		t.assert_equal(r.status, 200);
		let s = c._state.uci.network.lan2;
		t.assert_equal(s.proto, 'dhcp');
		t.assert_equal(s.ipaddr, null);
		t.assert_equal(s.netmask, null);
		t.assert_equal(s.metric, '5');
	});
	t.it('a JSON Patch with a test op on an old-proto field still switches proto', () => {
		let c = seeded();
		let r = ifaces.patch(c, jctx(), 'lan2', [
			{ op: 'test', path: '/ipaddrs', value: [ '10.1.0.1/24' ] },
			{ op: 'replace', path: '/proto', value: 'dhcp' },
		]);
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.network.lan2.proto, 'dhcp');
	});
	t.it('a JSON Patch that tests the whole document still switches proto', () => {
		let c = seeded();
		let r = ifaces.patch(c, jctx(), 'lan2', [
			{ op: 'test', path: '', value: ifaces.get_one(c, mctx(), 'lan2').body },
			{ op: 'replace', path: '/proto', value: 'dhcp' },
		]);
		t.assert_equal(r.status, 200, sprintf("%J", r.body));
	});
	t.it('a PATCH that names a field the proto does not take answers 422 conflict and writes nothing', () => {
		let c = seeded();
		let r = ifaces.patch(c, mctx(), 'wan2', { netmask: '255.255.255.0' });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(codes(r, 'netmask'), [ 'conflict' ]);
		t.assert_equal(c._state.uci.network.wan2.netmask, null);
	});
	t.it('an empty PATCH passes even when the section keeps a private_key from another proto', () => {
		t.assert_equal(ifaces.patch(seeded(), mctx(), 'wan2', null).status, 200);
		t.assert_equal(ifaces.patch(seeded(), mctx(), 'wan2', {}).status, 200);
	});
	t.it('a PUT that switches to dhcp but still sends the static addresses answers 422', () => {
		let r = ifaces.replace(seeded(), mctx(), 'lan2', { proto: 'dhcp', ipaddrs: [ '10.1.0.1/24' ] });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(codes(r, 'ipaddrs'), [ 'conflict' ]);
	});
	t.it('the sweep does not flag options a section stores for another proto', () => {
		let c = ubus.stub({ uci: { network: {
			wan3: { '.type': 'interface', '.anonymous': false, proto: 'dhcp',
			        ipaddr: '10.2.0.1', netmask: 'not-a-mask', listen_port: '51820' },
		} } });
		t.assert_deep_equal(ifaces.sweep(c), []);
	});
});

// The sweep exists so an operator can find sections a write would reject before
// a write finds them. It has to be the write path, not a simplified copy of it.
t.describe('handler.sweep', () => {
	let ifaces_mod = loadfile('src/resources/network.interfaces.uc')();
	let ifaces = handler.make(ifaces_mod, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});

	t.it('reports nothing for a section a write would accept', () => {
		let c = ubus.stub({ uci: { network: {
			lan: { '.type': 'interface', '.anonymous': false,
			       proto: 'static', ipaddr: '192.168.1.1', netmask: '255.255.255.0' },
		} } });
		t.assert_deep_equal(ifaces.sweep(c), []);
	});

	t.it('reports a section a write would reject, with the reason', () => {
		let c = ubus.stub({ uci: { network: {
			broken: { '.type': 'interface', '.anonymous': false, proto: 'static' },
		} } });
		let found = ifaces.sweep(c);
		t.assert_equal(length(found), 1);
		t.assert_equal(found[0].id, 'broken');
		let codes = [];
		for (let e in found[0].errors) push(codes, e.field + ":" + e.code);
		t.assert_true(length(codes) > 0);
	});

	// The constraint that is invisible from the outside: the read view masks
	// write-only secrets, so validating it naively reports every secret-holding
	// section as missing its own secret. On a wireguard-heavy router that
	// condemns the most important sections on the box.
	t.it('does not flag a wireguard interface whose key is set but masked on read', () => {
		let c = ubus.stub({ uci: { network: {
			wg0: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
			       addresses: ['10.9.0.1/24'],
			       private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=' },
		} } });
		t.assert_deep_equal(ifaces.sweep(c), []);
	});

	// Enum and range constraints live in schema_properties, enforced by
	// check_schema_types rather than validate(), so a sweep that ran only
	// validate() would miss a whole class of tightening while looking thorough.
	t.it('catches a schema-level violation, not just validate() failures', () => {
		let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let c = ubus.stub({ uci: { network: {
			vpn0: { '.type': 'interface', '.anonymous': false, proto: 'openvpn', ovpnproto: 'carrier-pigeon' },
		} } });
		let found = ifaces.sweep(c);
		t.assert_equal(length(found), 1);
		let seen = false;
		for (let e in found[0].errors)
			if (e.code == "not_in_enum") seen = true;
		t.assert_true(seen);
	});

	// A resource that throws on a section it cannot read is itself a finding, and
	// must not take the rest of the sweep down with it.
	t.it('turns a throwing resource into a finding rather than an exception', () => {
		let angry = {
			package: "network", type: "interface",
			fromUci: function() { die("cannot read this section"); },
			toUci: function(j) { return {}; },
			validate: function() { return []; },
			schema_properties: {},
		};
		let h = handler.make(angry, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let c = ubus.stub({ uci: { network: {
			lan: { '.type': 'interface', '.anonymous': false, proto: 'static' },
		} } });
		let found = h.sweep(c);
		t.assert_equal(length(found), 1);
		t.assert_equal(found[0].errors[0].code, "unreadable");
	});

	t.it('reports an anonymous section as unmanaged rather than skipping it', () => {
		let c = ubus.stub({ uci: { network: {
			cfg0abc: { '.type': 'interface', '.anonymous': true, proto: 'static' },
		} } });
		let found = ifaces.sweep(c);
		t.assert_equal(length(found), 1);
		t.assert_false(found[0].managed);
	});

	// Without it the sweep cannot tell a value that the daemon reads today from one that it
	// reads only once the section is enabled.
	t.it('says whether the daemon reads a value that a validate_new() rule refuses', () => {
		let h = handler.make({ ...rules_mod, validate_new: () => [
			{ field: 'target', code: 'invalid_format', message: 'a' },
			{ field: 'name', code: 'invalid_format', message: 'b', live: false },
		] }, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let c = with_zones();
		c._state.uci.firewall.r1 = { '.type': 'rule', '.anonymous': false, target: 'ACCEPT', src: 'wan' };
		let errs = h.sweep(c)[0].errors;
		t.assert_deep_equal(map(errs, (e) => [ e.field, e.live ]), [ [ 'target', true ], [ 'name', false ] ]);
	});
});

// The singleton sweep is a separate code path from the CRUD one and was, at one
// point, dead: written, registered nowhere, and reachable only through a caller
// that swallows exceptions. Both halves are covered here so a throw or a wrong
// binding cannot masquerade as "nothing wrong".
// The singleton PATCH path builds its own merge closure but goes through the same
// apply_patch_body, so it is covered by the same guard. Asserted rather than assumed,
// because the issue this fixes named both paths.
t.describe('handler.make_singleton object guard', () => {
	let defaults_mod = loadfile('src/resources/firewall.defaults.uc')();
	let sg = handler.make_singleton(defaults_mod, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	function seeded() {
		return ubus.stub({ uci: { firewall: {
			defaults: { '.type': 'defaults', '.anonymous': false,
			            input: 'ACCEPT', output: 'ACCEPT', forward: 'REJECT' },
		} } });
	}

	t.it('answers 422 for a PATCH body that is not an object', () => {
		for (let body in [ "a string", 42, [ "an", "array" ] ]) {
			let c = seeded();
			let r = sg.patch(c, ctx(), body);
			t.assert_equal(r.status, 422);
			t.assert_equal(r.body.errors[0].code, "invalid_type");
			t.assert_equal(c._state.uci.firewall.defaults.forward, 'REJECT');
		}
	});

	t.it('leaves an empty PATCH body a no-op', () => {
		let c = seeded();
		let r = sg.patch(c, ctx(), null);
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.forward, 'REJECT');
	});

	// v4 (#308): LuCI's model, a stored error counts for every write of the section, so a
	// singleton that holds one refuses them all until a write fixes it.
	t.it('refuses a write while the section holds a validate_new() error', () => {
		let strict = handler.make_singleton({ ...defaults_mod, validate_new: (b) =>
			(b.forward == 'REJECT') ? [ { field: 'forward', code: 'invalid_format', message: 'x' } ] : [],
		}, {
			tx: {
				acquire: function() { return {}; }, release: function() {},
				reload: function() { return null; }, check_services: function() { return null; },
			},
		});
		let r = strict.patch(seeded(), ctx(), { input: 'DROP' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'forward', 'invalid_format' ] ]);
		let c = seeded();
		c._state.uci.firewall.defaults.forward = 'DROP';
		t.assert_equal(strict.patch(c, ctx(), { forward: 'REJECT' }).status, 422);
	});

	t.it('refuses a write while the section holds a value outside the schema', () => {
		let c = seeded();
		c._state.uci.firewall.defaults.input = 'BOGUS';
		let r = sg.patch(c, ctx(), { forward: 'DROP' });
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'input', 'not_in_enum' ] ]);
		t.assert_equal(c._state.uci.firewall.defaults.forward, 'REJECT');
	});
});

t.describe('handler.make_singleton sweep', () => {
	let defaults_mod = loadfile('src/resources/firewall.defaults.uc')();
	let defaults = handler.make_singleton(defaults_mod, {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});

	t.it('reports nothing for a singleton a write would accept', () => {
		let c = ubus.stub({ uci: { firewall: {
			defaults: { '.type': 'defaults', '.anonymous': false,
			            input: 'ACCEPT', output: 'ACCEPT', forward: 'REJECT' },
		} } });
		t.assert_deep_equal(defaults.sweep(c), []);
	});

	t.it('reports a singleton a write would reject', () => {
		let c = ubus.stub({ uci: { firewall: {
			defaults: { '.type': 'defaults', '.anonymous': false,
			            input: 'MAYBE', output: 'ACCEPT', forward: 'REJECT' },
		} } });
		let found = defaults.sweep(c);
		t.assert_equal(length(found), 1);
		t.assert_equal(found[0].id, 'defaults');
		let seen = false;
		for (let e in found[0].errors)
			if (e.field == "input") seen = true;
		t.assert_true(seen);
	});

	t.it('reports nothing when the section is absent rather than throwing', () => {
		t.assert_deep_equal(defaults.sweep(ubus.stub({ uci: { firewall: {} } })), []);
	});
});

// uci cannot store an empty list, so `[]` means "no value", not "a value that is empty".
// The uci binding refuses a zero-length array and the old code discarded that answer:
// because the key was still present in new_opts, neither diff loop took its delete arm,
// so clearing a list returned 200 with the option untouched and a re-read still showed
// the old value. The stub used to accept `[]` too, which is why no unit test saw it.
t.describe('clearing a list option actually clears it', () => {
	function tx_ok() {
		return { acquire: function() { return {}; }, release: function() {},
		         reload: function() { return null; }, check_services: function() { return null; },
		         wg_apply: function() { return null; }, wg_reconcile: function() { return null; } };
	}
	function seeded() {
		let fx = require('resource_fixtures');
		let uci = fx.world();
		uci.dhcp = uci.dhcp ?? {};
		uci.dhcp.hclr = { '.anonymous': false, '.type': 'host',
		                  mac: '00:11:22:33:44:99', ip: '10.0.0.9', tag: 'guest' };
		return ubus.stub({ uci: uci });
	}
	let mod = loadfile('src/resources/dhcp.hosts.uc')();

	t.it('PATCH with an empty array deletes the uci option', () => {
		let conn = seeded();
		let h = handler.make(mod, { tx: tx_ok() });
		let r = h.patch(conn, ctx(), 'hclr', { tag: [] });
		t.assert_equal(r.status, 200);
		t.assert_equal(conn._state.uci.dhcp.hclr.tag, null);
	});

	t.it('PUT with an empty array deletes it too', () => {
		let conn = seeded();
		let h = handler.make(mod, { tx: tx_ok() });
		let r = h.replace(conn, ctx(), 'hclr', { macs: ['00:11:22:33:44:99'], ip: '10.0.0.9', tag: [] });
		t.assert_equal(r.status, 200);
		t.assert_equal(conn._state.uci.dhcp.hclr.tag, null);
	});

	t.it('a non-empty list is still written', () => {
		let conn = seeded();
		let h = handler.make(mod, { tx: tx_ok() });
		h.patch(conn, ctx(), 'hclr', { tag: ['a', 'b'] });
		t.assert_deep_equal(conn._state.uci.dhcp.hclr.tag, ['a', 'b']);
	});

	// The rule lives in bus.uc rather than in each write loop: there are six across
	// handler.uc and raw.uc, and teaching only two of them is what turned an accepted
	// create into a 500 in the first version of this fix.
	t.it('setting an empty list through the bus deletes the option', () => {
		let conn = seeded();
		conn.uci_set('dhcp', 'hclr', 'tag', []);
		t.assert_equal(conn._state.uci.dhcp.hclr.tag, null);
	});

	t.it('POST with an empty list is accepted, not refused', () => {
		let fx = require('resource_fixtures');
		let uci = fx.world();
		uci.dhcp = uci.dhcp ?? {};
		let conn = ubus.stub({ uci: uci });
		let h = handler.make(mod, { tx: tx_ok() });
		let r = h.create(conn, ctx(), { id: 'hnew', macs: ['00:11:22:33:44:aa'],
		                              ip: '10.0.0.77', tag: [] });
		t.assert_equal(r.status, 200);
		t.assert_equal(conn._state.uci.dhcp.hnew.tag, null);
	});

	// The bus counts a delete as a write, so the clear that toUci sends for a key the section does
	// not hold made a PATCH that changed nothing commit, and the commit rewrote the package.
	t.it('a PATCH that changes nothing clears no key that the section does not hold', () => {
		let rules = handler.make(loadfile('src/resources/network.rules.uc')(), { tx: tx_ok() });
		let conn = ubus.stub({ uci: { network: { r1: { '.type': 'rule', '.anonymous': false, src: '10.0.0.0/24', lookup: '100' } } } });
		t.assert_equal(rules.patch(conn, ctx(), 'r1', {}).status, 200);
		let lldpd = handler.make_singleton(loadfile('src/resources/lldpd.config.uc')(), { tx: tx_ok() });
		let conn2 = ubus.stub({ uci: { lldpd: { config: { '.type': 'lldpd', '.anonymous': false } } } });
		t.assert_equal(lldpd.patch(conn2, ctx(), {}).status, 200);
		t.assert_deep_equal(filter([ ...conn._state.uci_ops, ...conn2._state.uci_ops ], (op) => op[0] != 'commit'), []);
	});
});

// RFC 9110 13.1.2: a false If-None-Match is 304 for GET and HEAD, and 412 for everything
// else. uapi parsed the header for every verb and then dropped it on writes, so a caller
// asking for "only if absent" had the condition discarded and its write performed. The
// assertion that matters in each case below is that uci is untouched: a 412 returned after
// the commit would look identical from the status alone.
t.describe('handler If-None-Match on writes', () => {
	function seeded() {
		return ubus.stub({
			uci: {
				firewall: {
					z_lan: { '.type': 'zone', name: 'lan' },
					r_inm: { '.type': 'rule', '.anonymous': false, name: 'before',
					         target: 'ACCEPT', src: 'lan' },
				},
			},
		});
	}
	function cx(extra) {
		let c = { request_id: "01hx0000000000000000000000" };
		for (let k in (extra ?? {})) c[k] = extra[k];
		return c;
	}
	function current_etag() {
		return rules.get_one(seeded(), ctx(), 'r_inm').headers?.ETag;
	}

	t.it('* against an existing resource is refused, and writes nothing', () => {
		let c = seeded();
		let r = rules.patch(c, cx({ if_none_match: "*" }), 'r_inm', { name: 'after' });
		t.assert_equal(r.status, 412);
		t.assert_equal(r.body.code, 'precondition_failed');
		t.assert_equal(c._state.uci.firewall.r_inm.name, 'before');
	});

	t.it('a matching etag is refused, and writes nothing', () => {
		let c = seeded();
		let r = rules.patch(c, cx({ if_none_match: current_etag() }), 'r_inm', { name: 'after' });
		t.assert_equal(r.status, 412);
		t.assert_equal(c._state.uci.firewall.r_inm.name, 'before');
	});

	t.it('a non-matching etag lets the write through', () => {
		let c = seeded();
		let r = rules.patch(c, cx({ if_none_match: '"deadbeef0000"' }), 'r_inm', { name: 'after' });
		t.assert_equal(r.status, 200);
		t.assert_equal(c._state.uci.firewall.r_inm.name, 'after');
	});

	t.it('no precondition still writes', () => {
		let c = seeded();
		t.assert_equal(rules.patch(c, cx(), 'r_inm', { name: 'after' }).status, 200);
		t.assert_equal(c._state.uci.firewall.r_inm.name, 'after');
	});

	// 13.2.2 evaluates If-Match first, so a stale If-Match loses regardless of the other.
	t.it('a stale If-Match wins over a satisfiable If-None-Match', () => {
		let c = seeded();
		let r = rules.patch(c, cx({ if_match: '"stale0000"', if_none_match: '"other0000"' }),
		                    'r_inm', { name: 'after' });
		t.assert_equal(r.status, 412);
		t.assert_equal(c._state.uci.firewall.r_inm.name, 'before');
	});

	t.it('DELETE honours it too, and the section survives', () => {
		let c = seeded();
		let r = rules.remove(c, cx({ if_none_match: "*" }), 'r_inm');
		t.assert_equal(r.status, 412);
		t.assert_true(c._state.uci.firewall.r_inm != null);
	});
});

// The create-if-absent idiom, which is the case RFC 9110 13.1.2 most clearly says must
// proceed, and the one the first version of this change broke. A `create_if_missing`
// singleton stages its section before the precondition runs, so passing that stub made
// `If-None-Match: *` answer 412 for a resource GET reports as 404: the one request that
// should always succeed became the one that could not.
t.describe('If-None-Match: * still creates an absent singleton', () => {
	let ext = loadfile('src/resources/unbound.ext.uc')();
	function tx_ok() {
		return { acquire: function() { return {}; }, release: function() {},
		         reload: function() { return null; }, check_services: function() { return null; },
		         wg_apply: function() { return null; }, wg_reconcile: function() { return null; } };
	}
	function cx(extra) {
		let c = { request_id: "01hx0000000000000000000000" };
		for (let k in (extra ?? {})) c[k] = extra[k];
		return c;
	}
	function absent() {
		let fx = require('resource_fixtures');
		let u = fx.world();
		u.unbound_ext = {};
		return ubus.stub({ uci: u });
	}
	let h = handler.make_singleton(ext, { tx: tx_ok() });

	t.it('the resource really is absent to a reader', () => {
		t.assert_equal(h.get(absent(), cx()).status, 404);
	});
	t.it('* proceeds and creates it', () => {
		t.assert_equal(h.patch(absent(), cx({ if_none_match: "*" }), { enabled: true }).status, 200);
	});
	t.it('and still refuses once it exists', () => {
		let c = absent();
		h.patch(c, cx(), { enabled: true });
		t.assert_equal(h.patch(c, cx({ if_none_match: "*" }), { enabled: false }).status, 412);
	});
});

// A `list ip6prefix`, which LuCI writes for wireguard even with one prefix, answered 422 to
// every write: the read handed an array to a check that wanted a string.
t.describe('handler writes network/interfaces.ip6prefix as a list', () => {
	let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), {
		tx: {
			acquire: function() { return {}; }, release: function() {},
			reload: function() { return null; }, check_services: function() { return null; },
		},
	});
	let cx = () => ({ request_id: "01hx000000000000000000ip6p" });
	function seeded(prefix) {
		return ubus.stub({ uci: { network: {
			wg9: { '.type': 'interface', '.anonymous': false, proto: 'wireguard',
			       private_key: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=', addresses: [ '10.9.9.1/24' ],
			       ip6prefix: prefix },
		} } });
	}
	let prefix_sets = (c) => filter(c._state.uci_ops, (op) => op[0] == "set" && op[3] == "ip6prefix");
	function put_read(c) {
		let read = ifaces.get_one(c, cx(), 'wg9').body;
		delete read.runtime;
		return ifaces.replace(c, cx(), 'wg9', read);
	}
	t.it('a merge PATCH of another field answers 200 and leaves the list alone', () => {
		let c = seeded([ 'fd00:9::/48' ]);
		t.assert_equal(ifaces.patch(c, cx(), 'wg9', { auto: false }).status, 200);
		t.assert_deep_equal(prefix_sets(c), []);
		t.assert_deep_equal(c._state.uci.network.wg9.ip6prefix, [ 'fd00:9::/48' ]);
	});
	t.it('a PUT of the read writes one prefix as a scalar and two as a list', () => {
		let one = seeded([ 'fd00:9::/48' ]);
		t.assert_equal(put_read(one).status, 200);
		t.assert_equal(one._state.uci.network.wg9.ip6prefix, 'fd00:9::/48');
		let two = seeded([ 'fd00:9::/48', 'fd00:8::/48' ]);
		t.assert_equal(put_read(two).status, 200);
		t.assert_deep_equal(two._state.uci.network.wg9.ip6prefix, [ 'fd00:9::/48', 'fd00:8::/48' ]);
	});
	t.it('a string of two prefixes is refused with 422 invalid_type', () => {
		let c = seeded(null);
		let r = ifaces.patch(c, cx(), 'wg9', { ip6prefix: 'fd00:9::/48 fd00:8::/48' });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].code, "invalid_type");
		t.assert_equal(r.body.errors[0].field, "ip6prefix");
		t.assert_equal(c._state.uci.network.wg9.ip6prefix, null);
	});
	t.it('the sweep does not flag a stored list', () => {
		t.assert_deep_equal(ifaces.sweep(seeded([ 'fd00:9::/48', 'fd00:8::/48' ])), []);
	});
});

// uci resolves `@rule[0]` as well as a name. The stub does not, so this conn maps the position to
// the section the way libuci would.
t.describe('handler ids by position', () => {
	function positional() {
		let c = ubus.stub({ uci: { firewall: {
			z_lan: { '.type': 'zone', name: 'lan' },
			r1: { '.type': 'rule', '.anonymous': false, name: 'r', src: 'lan', target: 'ACCEPT' },
		} } });
		let get = c.uci_get;
		c.uci_get = (p, s, o) => get(p, s == "@rule[0]" ? "r1" : s, o);
		return c;
	}

	t.it('a PUT by position writes the named section and answers its name and ETag', () => {
		let c = positional();
		let body = { ...rules.get_one(c, ctx(), "@rule[0]").body, target: "DROP" };
		for (let k in [ "id", "managed", "runtime" ]) delete body[k];
		let r = rules.replace(c, ctx(), "@rule[0]", body);
		t.assert_equal(r.status, 200);
		t.assert_equal(r.body.id, "r1");
		t.assert_equal(c._state.uci.firewall.r1.target, "DROP");
		t.assert_equal(r.headers.ETag, rules.get_one(c, ctx(), "r1").headers.ETag);
	});
});

// A PATCH keeps an option that it does not name, and the read of proto static hides the options of
// other protos. The response was built from toUci's output, so it answered null for such an option
// that uci kept, and a client that stored the null deleted the option at its next apply.
t.describe('a write answers the section that it staged', () => {
	let ifaces = handler.make(loadfile('src/resources/network.interfaces.uc')(), { tx: {
		acquire: function() { return {}; }, release: function() {},
		reload: function() { return null; }, check_services: function() { return null; },
	} });
	const KEY = 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=';
	let seed = () => ubus.stub({ uci: { network: { wg1: { '.type': 'interface', '.anonymous': false, proto: 'static',
	                                                      ipaddr: [ '10.9.0.1/24' ], listen_port: '51820' } } } });
	let switch_to_wg = { proto: 'wireguard', private_key: KEY, addresses: [ '10.9.0.1/24' ] };

	t.it('a merge PATCH and a JSON Patch that switch static to wireguard answer the kept listen_port', () => {
		let jp = [ { op: 'replace', path: '/proto', value: 'wireguard' }, { op: 'add', path: '/private_key', value: KEY },
		           { op: 'add', path: '/addresses', value: switch_to_wg.addresses } ];
		for (let w in [ [ ctx(), switch_to_wg ], [ { ...ctx(), json_patch: true }, jp ] ]) {
			let c = seed();
			let r = ifaces.patch(c, w[0], 'wg1', w[1]);
			t.assert_equal(r.status, 200, r.body);
			t.assert_equal(r.body.listen_port, 51820);
			let got = ifaces.get_one(c, ctx(), 'wg1');
			delete r.body.runtime;
			delete got.body.runtime;
			t.assert_deep_equal(r.body, got.body);
			t.assert_equal(r.headers.ETag, got.headers.ETag);
		}
	});

	t.it('a PATCH that switches static to dhcp answers the hostname, clientid and peerdns that it keeps', () => {
		let c = ubus.stub({ uci: { network: { lan2: { '.type': 'interface', '.anonymous': false, proto: 'static',
		                                              ipaddr: [ '10.9.1.1/24' ], hostname: 'h', clientid: '01aa', peerdns: '0' } } } });
		let r = ifaces.patch(c, ctx(), 'lan2', { proto: 'dhcp' });
		t.assert_equal(r.status, 200, r.body);
		t.assert_deep_equal([ r.body.hostname, r.body.clientid, r.body.peerdns ], [ 'h', '01aa', false ]);
		let got = ifaces.get_one(c, ctx(), 'lan2');
		delete r.body.runtime;
		delete got.body.runtime;
		t.assert_deep_equal(r.body, got.body);
		t.assert_equal(r.headers.ETag, got.headers.ETag);
	});
});

// validate_new() runs over the secrets that the read masks, and the sweep gives its messages to a
// caller that holds only `:ro`, so a message that quoted a value could hand out a secret. Each probe
// puts a value into one field, over each fixture case, the case with each
// field null in turn, and the case with each value of an enum or boolean field. A probe holds a
// marker in shapes that the rules refuse, or is a number that a rule refuses and that can hold no
// marker, such as a port of 0. A context then runs the probes again with a marker of its own in
// every free-text field, so that a message that quotes a field other than the probed one holds a
// marker too.
t.describe('property: no validate_new() message holds a value of the section', () => {
	let fx = require('resource_fixtures');
	const MARK = "Qz7mark";
	const SINK = "'\"#" + MARK + "\\\x01\n" + MARK + ",10.0.0.1 6," + MARK + ":/08";
	let long = SINK, key = MARK;
	while (length(long) <= 1024) long += MARK;
	while (length(key) < 64) key += "x";
	const PROBES = [ MARK, SINK, long, key, [ MARK ], [ SINK ], [ long ], 9876543, -9876543, 0, -1 ];
	const QUOTED = regexp(MARK + "|9876543");
	let typed = (spec, want) => (type(spec.type) == "array") ? (want in spec.type) : spec.type == want;

	for (let c in fx.CASES) {
		let mod = loadfile('src/resources/' + c.file)();
		if (mod.validate_new == null) continue;
		t.it(sprintf("%s/%s", c.file, c.id), () => {
			let sp = mod.schema_properties;
			let fields = filter(keys(sp), (k) => !sp[k].readOnly);
			let text = filter(fields, (k) => sp[k].enum == null && sp[k].items?.enum == null
			                                 && (typed(sp[k], "string") || (typed(sp[k], "array") && typed(sp[k].items ?? {}, "string"))));
			let view = mod.fromUci({ '.name': c.id, '.anonymous': false, ...c.section }, null);
			delete view.runtime;
			for (let k in fields)
				if (sp[k].writeOnly && c.section[k] != null) view[k] = c.section[k];
			let marked = function(body) {
				let out = { ...body };
				for (let i = 0; i < length(text); i++)
					out[text[i]] = typed(sp[text[i]], "string") ? MARK + i : [ MARK + i ];
				return out;
			};
			let checked = 0, quoted = [], seen = {};
			let probe = function(base) {
				let fired = [];
				for (let f in fields)
					for (let p in PROBES)
						for (let e in mod.validate_new({ ...base, [f]: p }, null)) {
							checked++;
							push(fired, [ f, e.field, e.code, e.live, e.message ]);
							if (match(e.message, QUOTED)) push(quoted, [ f, e.field, e.message ]);
						}
				return sprintf("%J", fired);
			};
			// The markers run once for each set of errors that a context raises, because most values
			// of a long enum, such as wireless encryption, raise the same ones. A rule that a null
			// raises quotes a field that the probes reach anyway, so a null context runs without them.
			let contexts = [ [ view, true ] ];
			for (let k in fields) {
				push(contexts, [ { ...view, [k]: null }, false ]);
				for (let v in sp[k].enum ?? (typed(sp[k], "boolean") ? [ true, false ] : []))
					push(contexts, [ { ...view, [k]: v }, true ]);
			}
			for (let ctx in contexts) {
				let fired = probe(ctx[0]);
				if (ctx[1] && !seen[fired]) {
					seen[fired] = true;
					probe(marked(ctx[0]));
				}
			}
			t.assert_true(checked > 0, "no probe made validate_new() report an error");
			t.assert_deep_equal(slice(quoted, 0, 1), []);
		});
	}
});
