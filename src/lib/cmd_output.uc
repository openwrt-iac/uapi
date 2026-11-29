let ids = require('ids');

// What a command prints can quote any value of the config that it read, a write-only key
// among them. The error envelope reaches only the writer and keeps it. The diagnostics ring
// and syslog reach other readers and must not, so an error text marks each output that it
// carries, and these marks survive the concatenations and joins that nest one error in another.
// A message can also name a key that the client sent, control characters included, so each mark
// ends with a random id: a fixed mark let a client hide a part of its own error from the ring.
let open = null;
let close = null;

function unmarked(s) {
	return (open == null) ? s : join("", split(join("", split(s, open)), close));
}

// A transaction appends an output after its commit, where a throw would skip the restore, so a
// mark that cannot get its id drops the output: the writer then gets the text alone.
function append(text, output) {
	if (open == null) {
		let id;
		try { id = ids.new_ulid(); } catch (e) { return text; }
		open = "\x1e" + id;
		close = "\x1f" + id;
	}
	return text + open + ": " + (output ?? "") + close;
}

function for_writer(s) {
	return (type(s) == "string") ? unmarked(s) : s;
}

// A mark that the text does not close hides the rest of it: an output cut short must not leak.
function without_output(s) {
	if (type(s) != "string" || open == null) return s;
	let parts = split(s, open);
	let out = parts[0];
	for (let i = 1; i < length(parts); i++) {
		let end = index(parts[i], close);
		if (end >= 0) out += substr(parts[i], end + length(close));
	}
	return unmarked(out);
}

// A command can print without bound, a package script among them, and the request process runs on a
// router with little RAM, so a read keeps the last MAX_OUTPUT bytes, where a command prints its cause,
// from the start of a line, after a line "..." that no filter of lines drops. A client can also put
// the whole field in the context of a model. A caller that filters lines asks for whole lines only:
// the end of a line longer than the bound, such as a URL without its scheme, would pass its filter.
const MAX_OUTPUT = 4096;

function read_tail(f, whole_lines) {
	let kept = "", total = 0;
	for (let chunk = f.read(65536); length(chunk) > 0; chunk = f.read(65536)) {
		total += length(chunk);
		kept = substr(kept + chunk, -(MAX_OUTPUT + 1));
	}
	if (total <= MAX_OUTPUT) return kept;
	// When only whitespace follows the first newline, the window holds the end of one long last line.
	let start = index(kept, "\n") + 1;
	if (start == 0 || trim(substr(kept, start)) == "") {
		if (whole_lines) return "...\n";
		// A cut inside a UTF-8 sequence would make the body hold text that is not UTF-8.
		start = 1;
		while (start < length(kept) && (ord(kept, start) & 0xC0) == 0x80) start++;
	}
	return "...\n" + substr(kept, start);
}

return { append, for_writer, without_output, read_tail };
