#!/bin/sh
set -u
# Every gate must fail when the thing it checks is broken. This breaks each one on purpose
# and asserts it says so.
#
# It exists because `lint-emdash` shipped for several releases without ever running in CI:
# it lists tracked files with `git ls-files`, the CI container installed no git, and
# `|| true` turned the resulting failure into a pass. It reported success without reading a
# file, and nobody noticed, because from the outside a green check and a working check look
# identical. "The gate runs" and "the gate works" are different claims, and only a planted
# defect separates them.
#
# Probes run in a throwaway git worktree, so a mutation can never reach the tree you are
# working in and a failed run cannot leave your checkout dirty.
#
# Adding a gate means adding a probe. The completeness check at the end derives the gate
# list from the Makefile rather than a hand-kept copy, so a new gate with no probe fails
# this script instead of passing quietly.

cd "$(dirname "$0")/.." || exit 1
REPO=$(pwd)

WT=$(mktemp -d /tmp/uapi-gate-probe.XXXXXX)
cleanup() {
	cd "$REPO" || exit
	git worktree remove --force "$WT" >/dev/null 2>&1 || rm -rf "$WT"
}
trap cleanup EXIT INT TERM

git worktree add --detach -q "$WT" HEAD || {
	echo "FAIL: could not create the probe worktree; is this a git checkout?"
	exit 1
}

# The worktree starts at HEAD, so carry uncommitted work across: a gate and its probe
# usually arrive in the same commit, and a self-test that only ever sees HEAD would tell you
# the new gate does not work until after you commit it. Modified files come over as a patch,
# new ones by copy.
if ! git diff --quiet HEAD; then
	git diff --binary HEAD > "$WT/.probe.patch"
	( cd "$WT" && git apply .probe.patch >/dev/null 2>&1 || \
	  echo "  note: could not carry uncommitted changes into the probe worktree" )
	rm -f "$WT/.probe.patch"
fi
git ls-files --others --exclude-standard | while read -r f; do
	case "$f" in build/sdk*|build/sbom*) continue ;; esac
	mkdir -p "$WT/$(dirname "$f")" 2>/dev/null
	cp "$f" "$WT/$f" 2>/dev/null || true
done

# Commit that state inside the throwaway worktree, so the reset between probes returns to
# the tree under test rather than to HEAD. Detached and discarded with the worktree.
( cd "$WT" && git add -A >/dev/null 2>&1 && \
  git -c user.email=probe@localhost -c user.name=probe commit -q -m "probe baseline" \
  >/dev/null 2>&1 ) || true

# One function per mutation, so quoting stays one level deep.
mut_emdash() { printf '\nplanted \342\200\224 here\n' >> docs/testing.md; }
# One marker at a time: the v4 CHANGELOG kept a lone `<<<<<<< HEAD` and a lone `>>>>>>> <sha> (...)`
# after the rest of their blocks went, and a pattern can miss the separator by taking it for a
# heading underline.
mut_conflict_open() { printf '\n<<<<<<< HEAD\nours\n' >> CHANGELOG.md; }
mut_conflict_separator() { printf '\nours\n=======\ntheirs\n' >> CHANGELOG.md; }
mut_conflict_close() { printf '\ntheirs\n>>>>>>> 62ca2ef (test: a commit subject)\n' >> CHANGELOG.md; }

mut_md_long_line() { printf '\nA planted prose line that runs well past the eighty column limit that the Markdown lint gate enforces on every tracked file.\n' >> docs/testing.md; }

mut_syntax() { printf 'function (((\n' >> src/lib/values.uc; }

mut_reserved() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['properties']['count'] = {'type': 'string'}
json.dump(d, open(p, 'w'))
EOF
}

mut_dangling_ref() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['ProbeDangling'] = {'$ref': '#/components/schemas/Nope'}
json.dump(d, open(p, 'w'))
EOF
}

mut_if_without_then() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['allOf'] = [{'if': {'properties': {'hostname': {'const': 'x'}}}}]
json.dump(d, open(p, 'w'))
EOF
}

mut_unannotated_default() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/system.uc'); s = p.read_text()
i = s.index('function fromUci')
j = s.index('return {', i) + len('return {')
p.write_text(s[:j] + '\n\t\tprobe_f: section.probe_f ?? "x",' + s[j:])
EOF
}

# The string form was the only probed shape, so when 50 fields moved from normalize_bool
# to shell_bool the gate silently stopped seeing them and kept reporting OK. One probe per
# helper that takes a default, so the next reclassification cannot repeat it.
mut_unannotated_bool_default() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/dhcp.dnsmasq.uc'); s = p.read_text()
i = s.index('function fromUci')
j = s.index('return {', i) + len('return {')
p.write_text(s[:j] + '\n\t\tprobe_b: shell_bool(section.probe_b, true),' + s[j:])
EOF
}

mut_unannotated_fw_bool_default() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/firewall.zones.uc'); s = p.read_text()
i = s.index('function fromUci')
j = s.index('return {', i) + len('return {')
p.write_text(s[:j] + '\n\t\tprobe_b: fw_bool(section.probe_b, true),' + s[j:])
EOF
}

mut_doc_bad_path()   { printf '\nSee `src/lib/nope.uc`.\n' >> docs/testing.md; }
mut_doc_bad_symbol() { printf '\nHandled by `values.no_such_helper`.\n' >> docs/testing.md; }
mut_doc_bad_target() { printf '\nRun `make nope-target`.\n' >> docs/testing.md; }

# An announcement recorded in the ledger but absent from the published spec: the shape that
# left the list-reads-null change invisible to every generated client.
# 3.0.0 removed every announcement, so this plants an active ledger row instead of deleting a
# spec bullet. Same defect either way: a deprecation the published document does not carry.
mut_unannounced_deprecation() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/deprecations.md'); s = p.read_text()
row = "| `dhcp/hosts.probe_field` (request) | `dhcp/hosts.macs` | 3.0.0 | v4 | Invented by the gate self-test. |\n"
assert '## How to migrate' in s
s = s.replace('## How to migrate', row + '\n## How to migrate', 1)
p.write_text(s)
EOF
}

mut_doc_bad_claim() { printf '\nIt claims "no test prints this line".\n' >> docs/testing.md; }

mut_lock_audit_missing_row() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/lock-state-audit.md'); lines = p.read_text().split('\n')
kept = [l for l in lines if not l.startswith('| `src/lib/mgmt.uc` |')]
assert len(kept) == len(lines) - 1, 'mgmt.uc row not found'
p.write_text('\n'.join(kept))
EOF
}

mut_lock_audit_new_site() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/lib/mgmt.uc'); s = p.read_text()
a = 'function inbound_interface('
assert a in s, 'anchor not found'
p.write_text(s.replace(a, 'function probe_site() {\n\tlet f = fs.open("/dev/null", "r");\n\tif (f) f.close();\n}\n\n' + a, 1))
EOF
}

mut_lock_audit_wrong_range() {
	python3 - <<'EOF'
import pathlib, re
p = pathlib.Path('docs/lock-state-audit.md'); s = p.read_text()
s, n = re.subn(r'^(\| `src/lib/mgmt\.uc` \| )[0-9]+-[0-9]+', r'\g<1>1-3', s, count=1, flags=re.M)
assert n == 1, 'mgmt.uc row not found'
p.write_text(s)
EOF
}

mut_lock_audit_double_row() {
	python3 - <<'EOF'
import pathlib, re
p = pathlib.Path('docs/lock-state-audit.md'); s = p.read_text()
m = re.search(r'^\| `src/lib/mgmt\.uc` \|.*$', s, flags=re.M)
assert m, 'mgmt.uc row not found'
p.write_text(s[:m.end()] + '\n' + m.group(0) + s[m.end():])
EOF
}

mut_lock_audit_stale_count() {
	python3 - <<'EOF'
import pathlib, re
p = pathlib.Path('docs/lock-state-audit.md'); s = p.read_text()
s, n = re.subn(r'covers all ([0-9]+) sites', lambda m: 'covers all %d sites' % (int(m.group(1)) - 1), s, count=1)
assert n == 1, 'count claim not found'
p.write_text(s)
EOF
}

mut_lock_audit_blind_command() {
	python3 - <<'EOF'
import pathlib, re
p = pathlib.Path('docs/lock-state-audit.md'); s = p.read_text()
s, n = re.subn(r"^grep -rnE '[^']+' src/ cli/$", "grep -rnE 'probe_matches_nothing_zz' src/ cli/", s, count=1, flags=re.M)
assert n == 1, 'reproduction command not found'
p.write_text(s)
EOF
}

mut_code_unemitted() {
	python3 - <<'EOF'
import pathlib
q = chr(96)
p = pathlib.Path('docs/errors.md'); s = p.read_text()
anchor = '| 422  | ' + q + 'validation_failed' + q
row = '| 418  | ' + q + 'probe_teapot' + q + '  | invented for this probe |\n'
assert anchor in s, 'anchor row not found'
p.write_text(s.replace(anchor, row + anchor, 1))
EOF
}

mut_code_undocumented() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/lib/errors.uc'); s = p.read_text()
a = '\t"batch_partial_failure",'
assert a in s, 'enum anchor not found'
p.write_text(s.replace(a, a + '\n\t"probe_undocumented",', 1))
EOF
}

mut_stale_spec() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/system.uc'); s = p.read_text()
a = 'System hostname. A write takes'
assert a in s, 'description anchor not found'
p.write_text(s.replace(a, 'PROBE hostname. A write takes', 1))
EOF
}

# The compact copy and its check come from one script, so the probe breaks the copy in the way
# that a dict comparison would let through: the keys come out sorted.
mut_source_uncommitted() { printf '\n' >> src/raw.uc; }

mut_compact_reorders() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('tools/compact_json.py'); s = p.read_text()
a = 'separators=(",", ":")'
assert a in s, 'dump anchor not found'
p.write_text(s.replace(a, a + ', sort_keys=True', 1))
EOF
}

mut_dead_import() {
	python3 - <<'EOF'
from pathlib import Path
p = Path('src/resources/dhcp.servers.uc')
s = p.read_text()
p.write_text('let probe_unused_import = values.as_int;\n' + s, )
EOF
}

# Defined as well as exported: an export with no definition would be a different defect.
mut_dead_export() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/lib/values.uc'); s = p.read_text()
a = '\trequire_present, section_index,'
assert a in s, 'export anchor not found'
s = s.replace('function require_present(', 'function probe_dead_export() { return 1; }\n\nfunction require_present(', 1)
p.write_text(s.replace(a, '\trequire_present, section_index, probe_dead_export,', 1))
EOF
}

# docs/testing.md claims four shapes for lint-openapi-shape and two rules for
# lint-defaults; one of each was probed, so the rest were documented but unverified.
mut_read_nullable_missing() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
# Narrow the response type back to what it was before the marker existed. The gate has to
# notice from the code's own read behaviour, not from a list of properties in the test.
prop = d['components']['schemas']['SnmpdSystemResponse']['properties']['sys_descr']
prop['type'] = 'string'
json.dump(d, open(p, 'w'))
EOF
}

mut_type_enum_null_disagree() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
prop = d['components']['schemas']['Mwan3GlobalsRequest']['properties']['loglevel']
prop['enum'] = [v for v in prop['enum'] if v is not None]
json.dump(d, open(p, 'w'))
EOF
}

mut_required_undeclared() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['required'] = ['nope_field']
json.dump(d, open(p, 'w'))
EOF
}

mut_conditional_requires_undeclared() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
s = d['components']['schemas']['NetworkInterfacesRequest']
s['allOf'][0]['then']['anyOf'].append({'required': ['ipaddr']})
json.dump(d, open(p, 'w'))
EOF
}

mut_orphan_request_schema() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['GhostRequest'] = {'type': 'object', 'properties': {}}
json.dump(d, open(p, 'w'))
EOF
}

mut_request_field_not_in_response() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['DhcpHostsRequest']['properties']['ghost_field'] = {'type': 'string'}
json.dump(d, open(p, 'w'))
EOF
}

mut_empty_enum() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['properties']['hostname']['enum'] = []
json.dump(d, open(p, 'w'))
EOF
}

mut_pattern_beside_enum() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SnmpdGroupsRequest']['properties']['version']['pattern'] = '^([Vv]1|[Vv]2[Cc]|[Aa][Nn][Yy]|usm)$'
json.dump(d, open(p, 'w'))
EOF
}

mut_then_without_if() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['allOf'] = [{'then': {'required': ['hostname']}}]
json.dump(d, open(p, 'w'))
EOF
}

mut_marker_leak() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['NetworkInterfacesResponse']['properties']['ip6prefix']['x-uapi-write-string'] = True
json.dump(d, open(p, 'w'))
EOF
}

mut_nan_value() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['properties']['hostname']['maxLength'] = 'NaN'
json.dump(d, open(p, 'w'))
EOF
}

mut_hcl_keyword() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['SystemResponse']['properties']['resource'] = {'type': 'string'}
json.dump(d, open(p, 'w'))
EOF
}

mut_helper_flag_reads_fallback() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/lib/values.uc'); s = p.read_text()
a = 'limit: string_or_null(section.limit)'
assert a in s, 'read of limit not found'
p.write_text(s.replace(a, 'limit: string_or_null(section.limit) ?? "1/second"', 1))
EOF
}
mut_default_and_clear_on_omit() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/system.uc'); s = p.read_text()
a = 'log_remote:   { type: "boolean", default: true }'
assert a in s, 'default-carrying property not found'
p.write_text(s.replace(a, 'log_remote:   { type: "boolean", default: true, "x-uapi-clear-on-omit": true }', 1))
EOF
}

mut_clear_on_omit_reads_fallback() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/firewall.zones.uc'); s = p.read_text()
a = 'input: values.fw_enum(section.input, POLICIES),'
assert a in s, 'zone input read not found'
p.write_text(s.replace(a, 'input: values.fw_enum(section.input ?? "DROP", POLICIES),', 1))
EOF
}

mut_flag_set_misses_resource() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/adding-a-resource.md'); s = p.read_text()
i = s.index('The set today is')
j = s.index('`sqm/queues`', i)
p.write_text(s[:j] + '`sqm-queues`' + s[j + len('`sqm/queues`'):])
EOF
}

mut_flag_row_unnamed() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/resources.md'); s = p.read_text()
a = 'The three policies and `log_limit` carry `x-uapi-clear-on-omit`'
assert a in s, 'zone row not found'
p.write_text(s.replace(a, 'The three policies carry no flag', 1))
EOF
}

mut_flag_set_names_unflagged() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/adding-a-resource.md'); s = p.read_text()
a = 'The set today is\n'
assert a in s, 'set sentence not found'
p.write_text(s.replace(a, 'The set today is `dhcp/odhcpd`,\n', 1))
EOF
}

mut_flag_row_unflagged() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/resources.md'); s = p.read_text()
a = '| `dhcp/odhcpd` (singleton) | `config odhcpd` | '
assert a in s, 'dhcp/odhcpd row not found'
p.write_text(s.replace(a, a + 'Its `leasedir` carries `x-uapi-clear-on-omit`. ', 1))
EOF
}

mut_flag_set_sentence_gone() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/adding-a-resource.md'); s = p.read_text()
assert 'The set today is' in s, 'set sentence not found'
p.write_text(s.replace('The set today is', 'The flagged fields are', 1))
EOF
}

mut_flag_row_missing() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('docs/resources.md'); s = p.read_text()
lines = s.split('\n')
rows = [l for l in lines if l.startswith('| `sqm/queues` |')]
assert len(rows) == 1, 'sqm/queues row not found'
p.write_text('\n'.join(l for l in lines if l != rows[0]))
EOF
}

probed=""
failures=0

# probe <gate> <label> <expected-fragment> <mutation-function>
#
# The expected fragment matters as much as the exit code: a gate that fails for an
# unrelated reason (a syntax error in the gate itself, a missing tool) would otherwise read
# as a pass, which is the same mistake in a new costume. An empty fragment means only the
# exit code is checked, for gates whose output is a diff rather than a message.
probe() {
	gate=$1; label=$2; expect=$3; mutate=$4
	case " $probed " in *" $gate "*) : ;; *) probed="$probed $gate" ;; esac

	( cd "$WT" && git checkout -q -- . && $mutate ) >/dev/null 2>&1

	# A probe that changed nothing is a broken probe, not a blind gate. The two are
	# indistinguishable from the exit code alone, and telling them apart is the entire
	# point of this script.
	if ( cd "$WT" && git diff --quiet ); then
		printf '  %-38s PROBE CHANGED NOTHING (broken probe, not a blind gate)\n' "$label"
		failures=$((failures + 1))
		( cd "$WT" && git checkout -q -- . )
		return
	fi

	out=$( cd "$WT" && make "$gate" 2>&1 )
	rc=$?
	if [ "$rc" -eq 0 ]; then
		printf '  %-38s DID NOT FAIL: %s does not notice this\n' "$label" "$gate"
		failures=$((failures + 1))
	elif [ -n "$expect" ] && ! printf '%s' "$out" | grep -qF "$expect"; then
		printf '  %-38s failed, but not for the stated reason\n' "$label"
		printf '      wanted: %s\n' "$expect"
		printf '      got:    %s\n' "$(printf '%s' "$out" | grep -iE 'fail|error' | head -1 | cut -c1-88)"
		failures=$((failures + 1))
	else
		printf '  %-38s fails as designed\n' "$label"
	fi
	( cd "$WT" && git checkout -q -- . )
}

# accept <gate> <label> <mutation-function>
#
# The reverse of a probe: a well-formed change that the gate has to let through. A probe only
# proves that a gate fails, so it cannot show a gate that refuses the next correct commit. The
# deprecation rule did that to the first correct deprecation of a CRUD field, on its copy in
# <Base>Patch, which had lost the description.
accept() {
	gate=$1; label=$2; mutate=$3
	( cd "$WT" && git checkout -q -- . && $mutate ) >/dev/null 2>&1
	if ( cd "$WT" && git diff --quiet ); then
		printf '  %-38s CHANGED NOTHING (broken check)\n' "$label"
		failures=$((failures + 1))
	elif out=$( cd "$WT" && make "$gate" 2>&1 ); then
		printf '  %-38s passes as designed\n' "$label"
	else
		printf '  %-38s REFUSED by %s: %s\n' "$label" "$gate" "$(printf '%s' "$out" | head -1 | cut -c1-88)"
		failures=$((failures + 1))
	fi
	( cd "$WT" && git checkout -q -- . )
}

echo "=== each gate, broken on purpose ==="
probe lint-emdash        "em-dash in a tracked file"           "em-dash found in tracked files"    mut_emdash
probe lint-md-lines      "a Markdown line over 80 columns"     "over 80 columns"                   mut_md_long_line
probe lint-conflict-markers "an opening conflict marker"        "merge conflict marker found"       mut_conflict_open
probe lint-conflict-markers "a conflict separator left behind"  "merge conflict marker found"       mut_conflict_separator
probe lint-conflict-markers "a closing conflict marker"         "merge conflict marker found"       mut_conflict_close
probe lint-syntax        "ucode that does not parse"           "Syntax error"                      mut_syntax
probe lint-reserved      "a Terraform-reserved property name"  "Terraform meta-arguments"          mut_reserved
probe lint-refs          "a dangling ref"                      "dangling"                          mut_dangling_ref
mut_kernel_header_unpaired() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
r = d['paths']['/network/interfaces/{id}']['put']['responses']['200']
del r['headers']['X-Kernel-Applied']
json.dump(d, open(p, 'w'))
EOF
}

mut_managed_writable() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
del d['components']['schemas']['FirewallRulesResponse']['properties']['managed']['readOnly']
json.dump(d, open(p, 'w'))
EOF
}

mut_unaccounted_wire_name() {
	python3 - <<'EOF'
import pathlib
p = pathlib.Path('src/resources/network.routes.uc'); s = p.read_text()
# A second API name for a uci key another field already writes: the alias shape a major
# removes, planted on a resource that has none.
s = s.replace("\tif (json.gateway != null)   out.gateway = json.gateway;",
              "\tif (json.gateway != null)   out.gateway = json.gateway;\n\tif (json.via != null)       out.gateway = json.via;", 1)
s = s.replace('\t\tgateway:   { type: ["string", "null"],',
              '\t\tvia:       { type: ["string", "null"] },\n\t\tgateway:   { type: ["string", "null"],', 1)
p.write_text(s)
EOF
}

# v3 removed every deprecated property, so this plants one rather than stripping the reason
# off a real field. The rule guards the next deprecation, which is the only kind there is now.
mut_request_regrows_managed() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['FirewallRulesRequest']['properties']['managed'] = {'type': 'boolean'}
json.dump(d, open(p, 'w'))
EOF
}

mut_merge_patch_requires() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['WirelessInterfacesPatch']['required'] = ['device']
json.dump(d, open(p, 'w'))
EOF
}

mut_merge_patch_nested_required() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['FirewallRedirectsPatch']['properties']['match']['required'] = ['src_zone']
json.dump(d, open(p, 'w'))
EOF
}

mut_merge_patch_refuses_null() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
f = d['components']['schemas']['FirewallRulesPatch']['properties']['match']['properties']['family']
f['type'] = 'string'
f['enum'].remove(None)
json.dump(d, open(p, 'w'))
EOF
}

mut_merge_patch_kept_takes_null() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['NetworkInterfacesPatch']['properties']['proto']['type'] = ['string', 'null']
d['components']['schemas']['NetworkInterfacesPatch']['properties']['proto']['enum'].append(None)
json.dump(d, open(p, 'w'))
EOF
}

# In the module and regenerated, because the copy in <Base>Patch is the generator's work: a
# deprecation planted in the spec alone would not show what the generator drops.
mut_wellformed_deprecation() {
	python3 - <<'EOF'
import pathlib, re
p = pathlib.Path('src/resources/dhcp.hosts.uc'); s = p.read_text()
s, n = re.subn(r'(\n\t\tip:\s*\{[^\n]*?)description: "[^"]*"',
               r'\1deprecated: true, description: "Deprecated in 3.2.0: planted by the gate self-test"', s, count=1)
assert n == 1, 'ip property not found'
p.write_text(s)
EOF
	make -s openapi
}

mut_deprecated_no_reason() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
d['components']['schemas']['DhcpHostsResponse']['properties']['ip']['deprecated'] = True
json.dump(d, open(p, 'w'))
EOF
}

mut_etag_on_raw() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
r = d['paths']['/raw/{package}/{id}']['put']['responses']['200']
r.setdefault('headers', {})['ETag'] = {'$ref': '#/components/headers/ETag'}
json.dump(d, open(p, 'w'))
EOF
}

mut_etag_undeclared_on_curated() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
del d['paths']['/firewall/rules/{id}']['get']['responses']['200']['headers']['ETag']
json.dump(d, open(p, 'w'))
EOF
}

mut_reload_header_on_raw() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
r = d['paths']['/raw/{package}/{id}']['put']['responses']['200']
r.setdefault('headers', {})['X-Reload-Status'] = {'$ref': '#/components/headers/XReloadStatus'}
json.dump(d, open(p, 'w'))
EOF
}

mut_mgmt_header_undeclared() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
for verb in ('put', 'patch', 'delete'):
    for r in d['paths']['/network/interfaces/{id}'][verb]['responses'].values():
        (r.get('headers') or {}).pop('X-Mgmt-Path-Warning', None)
json.dump(d, open(p, 'w'))
EOF
}

mut_mgmt_header_wrong_verb() {
	python3 - <<'EOF'
import json
p = 'build/openapi.json'; d = json.load(open(p))
r = d['paths']['/network/interfaces/{id}']['get']['responses']['200']
r.setdefault('headers', {})['X-Mgmt-Path-Warning'] = {'$ref': '#/components/headers/XMgmtPathWarning'}
json.dump(d, open(p, 'w'))
EOF
}

probe lint-response-nullability "a response type that forbids a null it returns" "reads null but" mut_read_nullable_missing
probe lint-openapi-shape "a type admitting a null its enum refuses" "no null can validate" mut_type_enum_null_disagree
probe lint-openapi-shape "an if with no then"                  "constrains nothing"                mut_if_without_then
probe lint-openapi-shape "a then with no if"                   "then/else with no if"              mut_then_without_if
probe lint-openapi-shape "required names an undeclared prop"   "which the schema does not declare" mut_required_undeclared
probe lint-openapi-shape "a Request schema nothing references"   "describes a write that cannot happen" mut_orphan_request_schema
probe lint-openapi-shape "a request field the response omits"    "would emit it as computed"          mut_request_field_not_in_response
probe lint-openapi-shape "a conditional requiring an undeclared prop" "which this half does not declare" mut_conditional_requires_undeclared
probe lint-openapi-shape "an empty enum"                       "nothing can validate against it"   mut_empty_enum
probe lint-openapi-shape "a pattern beside an enum"            "sits beside an enum"               mut_pattern_beside_enum
probe lint-openapi-shape "a value that is the string NaN"      "evaluated to NaN"                  mut_nan_value
probe lint-openapi-shape "a source marker in the spec"         "must strip from both halves"       mut_marker_leak
probe lint-openapi-shape "a transaction header without its set" "declares only"                    mut_kernel_header_unpaired
probe lint-openapi-shape "a reload header on a raw write"      "never reaches attach_reload_headers" mut_reload_header_on_raw
probe lint-openapi-shape "an ETag on a raw write"              "set_etag_header is never reached"  mut_etag_on_raw
probe lint-openapi-shape "a writable managed property"        "must be readOnly"                 mut_managed_writable
probe lint-openapi-shape "a deprecation with no reason"       "does not open with"               mut_deprecated_no_reason
probe lint-openapi-shape "a derived field in a request schema"  "must not appear in a request schema" mut_request_regrows_managed
probe lint-openapi-shape "a merge-patch body that requires a field" "refuses a partial body"       mut_merge_patch_requires
probe lint-openapi-shape "a Patch that keeps a nested required" "with its \`required\` removed"    mut_merge_patch_nested_required
probe lint-openapi-shape "a Patch field that refuses null"     "sends to remove the field"         mut_merge_patch_refuses_null
probe lint-openapi-shape "a null taken where it is no removal" "although a null does not remove"   mut_merge_patch_kept_takes_null
probe lint-wire-names    "an unaccounted alias name"            "is read by toUci but never written" mut_unaccounted_wire_name
probe lint-openapi-shape "a curated GET not declaring its ETag" "does not declare it"              mut_etag_undeclared_on_curated
probe lint-openapi-shape "an emitted header declared nowhere"  "path(s) should declare the header" mut_mgmt_header_undeclared
probe lint-openapi-shape "a header on a verb that cannot emit it" "attach_mgmt_warning reaches"      mut_mgmt_header_wrong_verb
probe lint-reserved      "an HCL block keyword as a property"  "HCL block keywords"                mut_hcl_keyword
probe lint-defaults      "a fromUci default, unannotated"      "absent from schema_properties"     mut_unannotated_default
probe lint-defaults      "an unannotated shell_bool default"   "has fromUci default true but"      mut_unannotated_bool_default
probe lint-defaults      "an unannotated fw_bool default"      "has fromUci default true but"      mut_unannotated_fw_bool_default
probe lint-defaults      "default and clear-on-omit together"  ""                                  mut_default_and_clear_on_omit
probe lint-defaults      "a clear-on-omit read with a fallback" "its fromUci is not"               mut_clear_on_omit_reads_fallback
probe lint-defaults      "a flag of a schema helper, read with a fallback" "for a section without options"  mut_helper_flag_reads_fallback
probe lint-defaults      "a flagged resource left out of the set" "does not name \`sqm/queues\`"  mut_flag_set_misses_resource
probe lint-defaults      "a flagged resource row without the flag" "does not say which of its fields" mut_flag_row_unnamed
probe lint-defaults      "a flagged resource without a row"    "no row starts with"                mut_flag_row_missing
probe lint-defaults      "no sentence lists the flagged set"   "no sentence starts with"           mut_flag_set_sentence_gone
probe lint-defaults      "an unflagged resource in the set"    "whose fields carry no"             mut_flag_set_names_unflagged
probe lint-defaults      "an unflagged resource row with the flag" "but none does"                 mut_flag_row_unflagged
# lint-doc-refs carries seven distinct checks, so it gets seven probes: one passing check
# would otherwise vouch for six that were never exercised.
probe lint-doc-refs      "doc cites a missing path"            "path does not exist"               mut_doc_bad_path
probe lint-doc-refs      "doc cites a missing export"          "does not export"                   mut_doc_bad_symbol
probe lint-doc-refs      "doc cites a missing make target"     "defines no target"                 mut_doc_bad_target
probe lint-doc-refs      "a deprecation the spec omits"         "ledger announces"                  mut_unannounced_deprecation
probe lint-doc-refs      "a claim no test prints"               "no test prints this claim"         mut_doc_bad_claim
probe lint-doc-refs      "an error code nothing emits"         "nothing in src/ emits it"          mut_code_unemitted
probe lint-doc-refs      "an enum code nothing documents"      "appears nowhere in docs/errors.md" mut_code_undocumented
probe lint-lock-audit    "a site whose audit row is deleted"   "is not in docs/lock-state-audit.md" mut_lock_audit_missing_row
probe lint-lock-audit    "a new site with no audit row"        "is not in docs/lock-state-audit.md" mut_lock_audit_new_site
probe lint-lock-audit    "an audit range that holds no site"   "holds no acquisition"              mut_lock_audit_wrong_range
probe lint-lock-audit    "a site covered by two audit rows"    "is covered by 2 rows"              mut_lock_audit_double_row
probe lint-lock-audit    "a stale audit site count"            "the command finds"                 mut_lock_audit_stale_count
probe lint-lock-audit    "an audit command that finds nothing" "found no site"                     mut_lock_audit_blind_command
probe openapi-check      "a schema change not regenerated"     ""                                  mut_stale_spec
probe source             "a compact spec with its keys sorted" "parse to the same JSON value"       mut_compact_reorders
probe source             "an uncommitted change to the code"   "make source packs HEAD"            mut_source_uncommitted
probe coverage           "a module import nothing reads"    "DEAD MODULE IMPORTS"               mut_dead_import
probe coverage           "a lib export nothing uses"           "DEAD LIB EXPORTS"                  mut_dead_export

echo
echo "=== a well-formed change, let through ==="
accept lint-openapi-shape "a CRUD field deprecated with a reason" mut_wellformed_deprecation

echo
echo "=== every gate has a probe ==="
# Derived from the Makefile, not hand-listed, so a new gate cannot slip in unprobed.
chain=$(sed -n 's/^lint:[[:space:]]*//p' Makefile)
missing=""
for g in $chain; do
	case " $probed " in *" $g "*) : ;; *) missing="$missing $g" ;; esac
done
for g in openapi-check coverage source; do
	case " $probed " in *" $g "*) : ;; *) missing="$missing $g" ;; esac
done
if [ -n "$missing" ]; then
	echo "  gates with no demonstrated failure:$missing"
	echo ""
	echo "  Add a probe to tests/gate_selftest.sh. A gate nobody has seen fail is a gate"
	echo "  nobody knows works: lint-emdash passed in CI for releases without reading a file."
	failures=$((failures + 1))
else
	echo "  $(printf '%s' "$probed" | wc -w) gates probed, covering the Makefile lint chain plus openapi-check, coverage and source"
fi

echo
if [ "$failures" -gt 0 ]; then
	echo "FAIL: $failures check(s) did not behave as designed"
	exit 1
fi
echo "OK: every gate fails when the thing it checks is broken, and lets a well-formed change through"
