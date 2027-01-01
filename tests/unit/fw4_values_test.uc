let t = require('harness');
let values = require('values');

// The rows match the parsers of fw4.uc at 0aaebe8. fw4 keeps a fraction, which fw_burst refuses since nft
// does, and which fw_int drops since fw4 uses the number as a whole one.
function table(name, fn, rows) {
	t.it(name, () => {
		for (let r in rows) t.assert_deep_equal(fn(...r[0]), r[1], sprintf("%s(%J)", name, r[0]));
	});
}

t.describe('values: the parsers of fw4', () => {
	table("fw_limit", values.fw_limit, [
		[ [ "1000/sec" ], { rate: 1000, unit: "second" } ],
		[ [ "10" ], { rate: 10, unit: "second" } ],
		[ [ "! 5/h" ], { rate: 5, unit: "hour" } ],
		[ [ "3/days" ], null ],
		[ [ "10/" ], null ],
		[ [ [ "10/minute" ] ], null ],
	]);
	table("nft_overflows", values.nft_overflows, [
		[ [ { rate: 1, unit: "day" }, 213503 ], false ],
		[ [ { rate: 1, unit: "day" }, 213504 ], true ],
		[ [ { rate: 18446744073709551610, unit: "second" }, 0 ], false ],
		[ [ { rate: 18446744073709551611, unit: "second" }, 0 ], true ],
	]);
	table("fw_burst", values.fw_burst, [
		[ [ "0x10" ], 16 ], [ [ "1e3" ], 1000 ], [ [ "-1" ], -1 ], [ [ "16.5" ], null ], [ [ "x" ], null ], [ [ null ], null ],
		[ [ "99999999999999999999" ], null ],
	]);
	table("fw_icmp_families", values.fw_icmp_families, [
		[ [ "echo-request" ], { ipv4: true, ipv6: true } ],
		[ [ "host-unreachable" ], { ipv4: true } ],
		[ [ "packet-too-big" ], { ipv6: true } ],
		[ [ "255/255" ], { ipv4: true, ipv6: true } ],
		[ [ "256" ], null ],
		[ [ "Echo-Request" ], null ],
	]);
	table("fw_set_fields", values.fw_set_fields, [
		[ [ "src_ip dst_PORT" ], [ "src_ip", "dst_port" ] ], [ [ [ "n", "dest_m" ] ], [ "net", "dest_mac" ] ],
		[ [ [ "ip", "set" ] ], null ], [ [ null ], null ],
	]);
	table("fw_enum_family", values.fw_enum_family, [
		[ [ "inet" ], "ipv4" ], [ [ "IPv6" ], "ipv6" ], [ [ "*" ], "any" ], [ [ "foo" ], null ], [ [ null ], null ],
	]);
	table("fw_int", values.fw_int, [ [ [ "0x10" ], 16 ], [ [ "2.9" ], 2 ], [ [ "x" ], null ], [ [ null ], null ] ]);
	table("string_or_null", values.string_or_null, [ [ [ "a" ], "a" ], [ [ [ "a" ] ], null ] ]);
	table("fw_int", values.fw_int, [
		[ [ "0x10" ], 16 ], [ [ "1.5" ], 1 ], [ [ "-1" ], -1 ], [ [ "x" ], null ], [ [ [ "1" ] ], null ],
	]);
	table("fw_enum_family", values.fw_enum_family, [
		[ [ "inet6" ], "ipv6" ], [ [ "4" ], "ipv4" ], [ [ "*" ], "any" ], [ [ "ipx" ], null ],
	]);
	table("fw_set_fields", values.fw_set_fields, [
		[ [ "NET dst_p" ], [ "net", "dst_port" ] ],
		[ [ [ "src_ip", "mac" ] ], [ "src_ip", "mac" ] ],
		[ [ "ip set" ], null ],
		[ [ "SRC_ip" ], null ],
	]);
});
