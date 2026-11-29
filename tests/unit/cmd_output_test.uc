let t = require('harness');
let o = require('cmd_output');

t.describe('cmd_output', () => {
	t.it('gives the writer the text and the output, and the other readers only the text', () => {
		let e = o.append("dnsmasq exited with code 1", "bad option at line 2: key=SECRET");
		t.assert_equal(o.for_writer(e), "dnsmasq exited with code 1: bad option at line 2: key=SECRET");
		t.assert_equal(o.without_output(e), "dnsmasq exited with code 1");
	});

	t.it('drops the output when its mark cannot get an id, since a throw after a commit skips the restore', () => {
		let real_ids = global.modules.ids, real = global.modules.cmd_output, fresh;
		global.modules.ids = { ...real_ids, new_ulid: () => die("ids.read_random: could not open /dev/urandom") };
		delete global.modules.cmd_output;
		try {
			fresh = require('cmd_output');
		} catch (e) {
			global.modules.ids = real_ids;
			global.modules.cmd_output = real;
			die(e);
		}
		global.modules.ids = real_ids;
		global.modules.cmd_output = real;
		let e = fresh.append("firewall exited with code 1", "SECRET");
		t.assert_equal(fresh.for_writer(e), "firewall exited with code 1");
		t.assert_equal(fresh.without_output(e), "firewall exited with code 1");
	});

	t.it('keeps the marks through a nested error, and removes each output', () => {
		let e = o.append("fw exited with code 2", "SECRET1") + "; reload during restore failed: "
		        + o.append("fw exited with code 3", "SECRET2\nmore");
		t.assert_equal(o.for_writer(e), "fw exited with code 2: SECRET1; reload during restore failed: fw exited with code 3: SECRET2\nmore");
		t.assert_equal(o.without_output(e), "fw exited with code 2; reload during restore failed: fw exited with code 3");
	});

	t.it('keeps an output whole between its marks, even when it prints the mark characters', () => {
		let e = o.append("wg set on wg0 failed", "a\x1f SECRET \x1eb");
		t.assert_equal(o.for_writer(e), "wg set on wg0 failed: a\x1f SECRET \x1eb");
		t.assert_equal(o.without_output(e), "wg set on wg0 failed");
	});

	t.it('leaves the mark characters of a key that a message names, and still removes the output', () => {
		let e = "Request body: a\x1eb\x1fc holds a control character; " + o.append("fw exited with code 2", "SECRET");
		t.assert_equal(o.for_writer(e), "Request body: a\x1eb\x1fc holds a control character; fw exited with code 2: SECRET");
		t.assert_equal(o.without_output(e), "Request body: a\x1eb\x1fc holds a control character; fw exited with code 2");
	});

	t.it('hides the rest of a text whose mark does not close', () => {
		let e = o.append("dnsmasq refuses its config main", "SECRET");
		t.assert_equal(o.without_output(substr(e, 0, length(e) - 1)), "dnsmasq refuses its config main");
	});

	// Reads `s` in chunks of n bytes, as a pipe gives what the command has written so far.
	function reader(s, n) {
		let at = 0;
		return { read: (want) => { let c = substr(s, at, n ?? want); at += length(c); return c; } };
	}

	function repeat(s, n) {
		let out = "";
		for (let i = 0; i < n; i++) out += s;
		return out;
	}

	t.it('reads an output of up to 4096 bytes whole', () => {
		t.assert_equal(o.read_tail(reader("short\n")), "short\n");
		let full = repeat("a", 4095) + "\n";
		t.assert_equal(o.read_tail(reader(full, 1000)), full);
		t.assert_equal(o.read_tail(reader("")), "");
	});

	t.it('keeps the last whole lines of a long output, where a command prints its cause', () => {
		let r = o.read_tail(reader(repeat("line of the output\n", 1000) + "ERROR: CAUSE\n", 700));
		t.assert_match(r, /^\.\.\.\nline of the output\n/);
		t.assert_equal(substr(r, -13), "ERROR: CAUSE\n");
		t.assert_true(length(r) <= 4 + 4096, sprintf("%d bytes", length(r)));
	});

	t.it('keeps a line that starts right where the 4096 bytes start', () => {
		let last = repeat("y", 4095) + "\n";
		t.assert_equal(o.read_tail(reader(repeat("x", 10) + "\n" + last)), "...\n" + last);
	});

	// A filter of lines would keep a URL that the cut left without its scheme, its token included.
	t.it('drops a line that the cut starts in, so no part of it reaches a body', () => {
		let r = o.read_tail(reader("WARNING: https://host/" + repeat("S", 5000) + "/packages.adb: error\nend\n", 999));
		t.assert_equal(r, "...\nend\n");
	});

	t.it('keeps the end of a last line longer than the bound, unless the caller asks for whole lines', () => {
		let line = "Error: " + repeat("S", 5000) + "CAUSE";
		t.assert_equal(o.read_tail(reader(line)), "...\n" + substr(line, -4096));
		t.assert_equal(o.read_tail(reader(line), true), "...\n");
	});

	t.it('keeps the end of a long last line that ends with a newline or an empty line', () => {
		let line = "Error: " + repeat("S", 5000) + "CAUSE";
		t.assert_equal(o.read_tail(reader(line + "\n")), "...\n" + substr(line + "\n", -4096));
		t.assert_equal(o.read_tail(reader(line + "\n\n")), "...\n" + substr(line + "\n\n", -4096));
		t.assert_equal(o.read_tail(reader(line + "\n"), true), "...\n");
	});

	t.it('cuts a long line at the start of a UTF-8 character', () => {
		let line = repeat("€", 1366);
		t.assert_equal(o.read_tail(reader(line)), "...\n" + substr(line, 3));
	});

	t.it('leaves a text without output and a value that is not a string as they are', () => {
		t.assert_equal(o.without_output("dnsmasq stopped after the reload"), "dnsmasq stopped after the reload");
		t.assert_equal(o.for_writer("x"), "x");
		t.assert_equal(o.without_output(null), null);
		t.assert_deep_equal(o.for_writer([ "a" ]), [ "a" ]);
	});
});
