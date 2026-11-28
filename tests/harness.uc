let stack = [];
let passed = 0;
let failed = 0;
let failures = [];

function describe(name, fn) {
	push(stack, name);
	fn();
	pop(stack);
}

function context_label(name) {
	let parts = [];
	for (let s in stack) push(parts, s);
	push(parts, name);
	return join(" > ", parts);
}

function it(name, fn) {
	let label = context_label(name);
	try {
		fn();
		passed++;
		printf("  pass: %s\n", label);
	} catch (e) {
		failed++;
		let msg = type(e) == "object" ? (e.message ?? sprintf("%J", e)) : "" + e;
		push(failures, sprintf("%s: %s", label, msg));
		printf("  FAIL: %s\n        %s\n", label, msg);
	}
}

function deep_equal(a, b) {
	if (type(a) != type(b)) return false;
	if (type(a) == "array") {
		if (length(a) != length(b)) return false;
		for (let i = 0; i < length(a); i++)
			if (!deep_equal(a[i], b[i])) return false;
		return true;
	}
	if (type(a) == "object") {
		let ka = keys(a), kb = keys(b);
		if (length(ka) != length(kb)) return false;
		for (let k in ka)
			if (!deep_equal(a[k], b[k])) return false;
		return true;
	}
	return a === b;
}

function assert_equal(actual, expected, msg) {
	if (actual !== expected)
		die(sprintf("%s: expected %J, got %J",
		            msg ?? "assert_equal", expected, actual));
}

function assert_deep_equal(actual, expected, msg) {
	if (!deep_equal(actual, expected))
		die(sprintf("%s: expected %J, got %J",
		            msg ?? "assert_deep_equal", expected, actual));
}

function assert_true(actual, msg) {
	if (!actual)
		die(sprintf("%s: expected truthy, got %J",
		            msg ?? "assert_true", actual));
}

function assert_false(actual, msg) {
	if (actual)
		die(sprintf("%s: expected falsy, got %J",
		            msg ?? "assert_false", actual));
}

function assert_throws(fn, msg) {
	let threw = false;
	try { fn(); } catch (e) { threw = true; }
	if (!threw)
		die(msg ?? "assert_throws: expected throw, none happened");
}

function assert_match(str, pattern, msg) {
	if (!match(str, pattern))
		die(sprintf("%s: %J does not match %J",
		            msg ?? "assert_match", str, pattern));
}

// Loads the modules of src/lib named in `names`, in order, against `stubs`, such as { fs: ... }, in
// place of the modules that they name, and returns the last one. Each is cached under its name
// while the next loads, so that one's require() finds the copy that uses the stubs. The cache is
// put back afterwards, also when a load throws, and a module that the call loaded for the first
// time leaves it: run_unit.uc runs every test file in one process, so either would hand a stub to
// the files after this one.
function load_with(stubs, names) {
	let cache = global.modules;
	let before = { ...cache };
	for (let n, m in stubs) cache[n] = m;
	let mod, caught = null;
	try {
		for (let n in names) mod = cache[n] = loadfile(`src/lib/${n}.uc`)();
	} catch (e) {
		caught = e;
	}
	for (let n in keys(cache))
		if (!(n in before)) delete cache[n];
	for (let n, m in before) cache[n] = m;
	if (caught != null) die(caught);
	return mod;
}

function load_with_fs(stub, names) {
	return load_with({ fs: stub }, names);
}

// ucode-mod-digest, which the unit hosts lack. 64 hex characters, as sha256 gives, that differ for
// the names that the tests hash.
const digest = {
	sha256: function(s) {
		let h = 0;
		for (let i = 0; i < length(s); i++) h = (h * 31 + ord(s, i)) % 4294967296;
		return sprintf("%064x", h);
	},
};

function summary() {
	printf("\n%d passed, %d failed\n", passed, failed);
	if (failed > 0) {
		print("\nFailures:\n");
		for (let f in failures) printf("  - %s\n", f);
		exit(1);
	}
}

// A popen handle whose read gives `text` once and then "", as a pipe at its end does: a reader that
// loops until "" never ends on a stub that gives the same text on each call.
function pipe(text, code) {
	let left = text ?? "";
	return { read: () => { let r = left; left = ""; return r; }, close: () => code };
}

return {
	describe,
	it,
	assert_equal,
	assert_deep_equal,
	assert_true,
	assert_false,
	assert_throws,
	assert_match,
	load_with,
	load_with_fs,
	pipe,
	digest,
	summary,
};
