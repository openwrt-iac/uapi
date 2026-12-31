let t = require('harness');
let ubus = require('bus');
let handler = require('handler');

let ctx = { request_id: "01hx0000000000000000000000" };
let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
const SECTIONS = {
	rules:     { '.type': 'rule', target: 'ACCEPT', src: 'lan' },
	redirects: { '.type': 'redirect', src: 'lan' },
	nat:       { '.type': 'nat', target: 'ACCEPT' },
};
const ALL = { start_date: '2026-01-02', stop_date: '2026-12-31T23:59', start_time: '22:00', stop_time: '6:30:05',
              weekdays: 'Mon Tue', utc_time: '1' };
const READ = { ...ALL, weekdays: [ 'Mon', 'Tue' ], utc_time: true };

function each(fn) {
	for (let name, section in SECTIONS) {
		let h = handler.make(loadfile(sprintf('src/resources/firewall.%s.uc', name))(), { tx });
		let box = (s) => ubus.stub({ uci: { firewall: {
			z: { '.type': 'zone', '.anonymous': false, name: 'lan' },
			s: { '.anonymous': false, ...section, ...s },
		} } });
		fn(h, box, name);
	}
}

let match_of = (h, c) => h.get_one(c, ctx, 's').body.match;
let stored = (c) => c._state.uci.firewall.s;
let codes = (r) => map(r.body.errors ?? [], (e) => [ e.field, e.code ]);
let swept = (h, c) => map(filter(h.sweep(c), (f) => f.id == 's')[0]?.errors ?? [], (e) => [ e.field, e.code, e.live ]);

t.describe('firewall schedule', () => {
	t.it('reads each option, and the defaults when unset', () => {
		each((h, box, name) => {
			let set = match_of(h, box(ALL)), unset = match_of(h, box({}));
			for (let f, v in READ) {
				t.assert_deep_equal(set[f], v, name + "." + f);
				t.assert_equal(unset[f], f == "utc_time" ? false : null, name + "." + f);
			}
		});
	});

	t.it('writes weekdays as one option, and a null PATCH and a PUT without a field remove it', () => {
		each((h, box, name) => {
			let c = box({});
			t.assert_equal(h.patch(c, ctx, 's', { match: READ }).status, 200, name);
			for (let f, v in ALL) t.assert_equal(stored(c)[f], v, name + "." + f);
			for (let f in ALL) {
				c = box(ALL);
				let read = h.get_one(c, ctx, 's').body;
				delete read.runtime;
				delete read.match[f];
				t.assert_equal(h.patch(c, ctx, 's', { match: { [f]: null } }).status, 200, name + "." + f);
				t.assert_equal(stored(c)[f], null, name + "." + f);
				c = box(ALL);
				t.assert_equal(h.replace(c, ctx, 's', read).status, 200, name + "." + f);
				t.assert_equal(stored(c)[f], null, name + "." + f);
			}
		});
	});

	t.it('reads the spellings of a day that fw4 takes, and a negated list as the other days', () => {
		each((h, box, name) => {
			let read = (v) => match_of(h, box({ weekdays: v })).weekdays;
			t.assert_deep_equal(read('sunday  MON t'), [ 'Sun', 'Mon', 'Tue' ], name);
			for (let v in [ '!Sat Sun', ' ! sat sun' ])
				t.assert_deep_equal(read(v), [ 'Mon', 'Tue', 'Wed', 'Thu', 'Fri' ], name);
			let c = box({ weekdays: '!Sat Sun' });
			t.assert_equal(h.patch(c, ctx, 's', { name: 'x', match: { start_time: '8' } }).status, 200, name);
			t.assert_equal(stored(c).weekdays, '!Sat Sun', name);
		});
	});

	t.it('refuses a date or a time for which fw4 skips the section, stored or sent', () => {
		const BAD = {
			start_date: [ '1969-01-01', '2039', '2026-13-01', '2026-01-32', '26-01-01', '2026-01-01T24', '2026-01-01 10:00', '2026-01-01T10:60' ],
			start_time: [ '24', '12:60', '12:00:60', '9am', '-1' ],
		};
		BAD.stop_date = BAD.start_date;
		BAD.stop_time = BAD.start_time;
		each((h, box, name) => {
			for (let f, bad in BAD)
				for (let v in bad) {
					t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { match: { [f]: v } })), [ [ "match." + f, "invalid_format" ] ], v);
					t.assert_deep_equal(codes(h.patch(box({ [f]: v }), ctx, 's', { name: 'x' })), [ [ "match." + f, "invalid_format" ] ], v);
				}
			for (let v in [ '1970', '2038-12-31T23:59:59', '2026-2-3T4:5' ])
				t.assert_equal(h.patch(box({}), ctx, 's', { match: { start_date: v } }).status, 200, v);
			t.assert_equal(h.patch(box({}), ctx, 's', { match: { weekdays: [ 'Monday' ] } }).status, 422, name);
		});
	});

	t.it('refuses a stop_date before the start_date, and takes a time that runs over midnight', () => {
		each((h, box, name) => {
			let status = (s, body) => h.patch(box(s), ctx, 's', body).status;
			let swapped = { start_date: '2026-02-31', stop_date: '2026-03-01' };
			t.assert_deep_equal(codes(h.patch(box({}), ctx, 's', { match: swapped })), [ [ "match.stop_date", "conflict" ] ], name);
			t.assert_equal(status(swapped, { name: 'x' }), 422, name);
			t.assert_equal(status({ ...swapped, enabled: '0' }, { name: 'x' }), 200, name);
			t.assert_equal(status({ enabled: '0' }, { match: swapped }), 422, name);
			t.assert_equal(status({ start_date: '2026-03-01' }, { match: { stop_date: '2026-03' } }), 200, name);
			t.assert_equal(status({}, { match: { start_time: '22:00', stop_time: '06:00' } }), 200, name);
		});
	});

	t.it('a value that fw4 refuses reads null and is a live error, and a write replaces it', () => {
		each((h, box, name) => {
			for (let bad in [ { weekdays: [ 'Mon' ] }, { weekdays: 'Mon foo' }, { weekdays: '! M T W Th F S Su' },
			                  { utc_time: 'YES' }, { start_date: [ '2026' ] }, { stop_date: [ '2026' ] },
			                  { start_time: [ '8' ] }, { stop_time: [ '8' ] } ]) {
				let f = keys(bad)[0], label = sprintf("%s %J", name, bad), c = box(bad);
				t.assert_equal(match_of(h, c)[f], null, label);
				t.assert_deep_equal(swept(h, c), [ [ "match." + f, "invalid_format", true ] ], label);
				t.assert_equal(h.patch(c, ctx, 's', { name: 'x', match: { mark: '1' } }).status, 422, label);
				t.assert_equal(h.patch(c, ctx, 's', { match: { [f]: READ[f] } }).status, 200, label);
				t.assert_equal(stored(c)[f], ALL[f], label);
				c = box(bad);
				t.assert_equal(h.patch(c, ctx, 's', { match: { [f]: null } }).status, 200, label);
				t.assert_equal(stored(c)[f], null, label);
			}
		});
	});
});
