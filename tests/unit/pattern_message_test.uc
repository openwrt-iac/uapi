let t = require('harness');
let fs = require('fs');

// A refusal answers the message in place of the regex, so a message must state the rules of its
// pattern: a value that keeps them all matches, and a refused value breaks one of them. The limit of
// 63 characters of a label is left to the tests of each module.
const LETTERS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
const ALNUM = LETTERS + "0123456789";
const ALPHABET = "aA1_-.* \t";

function only(s, chars) { return length(filter(split(s, ""), (c) => index(chars, c) < 0)) == 0; }
function holds(s, chars) { return length(filter(split(s, ""), (c) => c != "" && index(chars, c) >= 0)) > 0; }
function first(s) { return substr(s, 0, 1); }
function last(s) { return substr(s, length(s) - 1); }
function host_name(s) {
	return s != "" && index(ALNUM + "_", first(s)) >= 0 && (!holds(s, "-.") || index(ALNUM, last(s)) >= 0);
}
function labels(s, ok) { return length(filter(split(s, "."), (l) => length(l) < 1 || length(l) > 63 || !ok(l))) == 0; }

const RULES = {
	"must be a priority from 1 to 65535 and a domain name, then optionally the addresses, joined by commas, and the parameters, each starting with its name, all separated by spaces":
		(s) => { let w = filter(split(s, /[ \t]/), (e) => e != ""); return length(w) >= 2 && only(w[0], "0123456789") && int(w[0]) > 0 && int(w[0]) <= 65535; },
	"must be a host name or an address, in one word that holds a character other than 0, a dot and a colon, so not 0.0.0.0 or ::":
		(s) => !holds(s, " \t") && length(filter(split(s, ""), (c) => index("0.:", c) < 0)) > 0,
	"must be 4 to 255 bytes long": (s) => length(s) >= 4 && length(s) <= 255,
	"must not end with a dot": (s) => last(s) != ".",
	"must be one word, with no space or tab": (s) => !holds(s, " \t"),
	"must be labels of 1 to 63 letters, digits, underscores and dashes, joined by dots, in a name that starts with a letter, a digit or an underscore and, if it holds a dash or a dot, ends with a letter or a digit, so it takes no final dot":
		(s) => host_name(s) && labels(s, (l) => only(l, ALNUM + "_-")),
	"must be labels of 1 to 63 letters, digits and dashes, joined by dots, each label starting with a letter, a digit or an underscore and, if it has two characters or more, ending with a letter or a digit, with no wildcard and no final dot":
		(s) => labels(s, (l) => index(ALNUM + "_", first(l)) >= 0 && only(substr(l, 1), ALNUM + "-")
		                        && (length(l) == 1 || index(ALNUM, last(l)) >= 0)),
	"must be a name of letters, digits, underscores, dashes and dots that starts with a letter, a digit or an underscore and, if it holds a dash or a dot, ends with a letter or a digit, so it takes no final dot, and a name with a dot must also hold a letter, an underscore or a dash":
		(s) => host_name(s) && only(s, ALNUM + "_-.") && (!holds(s, ".") || holds(s, LETTERS + "_-")),
};

function messages(spec, path, out) {
	if (type(spec) != "object") return out;
	if (exists(spec, "x-uapi-pattern-message")) push(out, { path, spec });
	for (let k in [ "x-uapi-write", "x-uapi-read", "items" ]) messages(spec[k], path + " " + k, out);
	for (let k, s in (type(spec.properties) == "object") ? spec.properties : {}) messages(s, path + " " + k, out);
	return out;
}

let found = [];
let files = fs.lsdir('src/resources') ?? [];
sort(files);
for (let f in files)
	if (match(f, /\.uc$/))
		for (let field, spec in loadfile('src/resources/' + f)().schema_properties ?? {})
			messages(spec, f + " " + field, found);

let strings = [ "" ], level = [ "" ];
for (let i = 0; i < 4; i++) {
	let next = [];
	for (let p in level)
		for (let c in split(ALPHABET, "")) push(next, p + c);
	strings = [ ...strings, ...next ];
	level = next;
}

t.describe('x-uapi-pattern-message', () => {
	t.it('is found in the modules', () => t.assert_true(length(found) > 0));
	for (let m in found)
		t.it(m.path + " states the rules of its pattern", () => {
			let rules = RULES[m.spec["x-uapi-pattern-message"]];
			t.assert_true(m.spec.pattern != null, "the message has no pattern beside it");
			t.assert_true(rules != null, "no rules for: " + m.spec["x-uapi-pattern-message"]);
			let re = regexp(m.spec.pattern);
			for (let s in strings) t.assert_equal(match(s, re) != null, rules(s), sprintf("%J", s));
		});
});
