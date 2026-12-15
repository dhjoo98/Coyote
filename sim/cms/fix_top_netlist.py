"""Make the cms_subsystem_0 top-level sim netlist use the real sub-IP netlists.
The top netlist is synthesized with its sub-IPs as black boxes: it carries empty port-only modules named
cms_subsystem_0_bd_7485_<x>, while each sub-IP's own netlist defines bd_7485_<x>. Drop the stubs and point the
instances at the real modules. Usage: fix_top_netlist.py <top_sim_netlist.v> <out.v> <sub-IP netlist>..."""
import re, sys
top, out, subs = sys.argv[1], sys.argv[2], sys.argv[3:]
real = set()
for f in subs:
    real |= set(re.findall(r'^module\s+(\w+)', open(f).read(), re.M))
s = open(top).read()
mods = re.findall(r'^module\s+(cms_subsystem_0_(bd_7485_\w+))', s, re.M)
n = 0
for stub, name in mods:
    if name not in real: continue
    body = re.search(r'^module\s+%s\b.*?^endmodule\s*\n' % re.escape(stub), s, re.M | re.S)
    if body and 'endmodule' in body.group(0) and not re.search(r'^\s*(assign|always|\w+\s+#?\(?.*\binst\b)', body.group(0), re.M) and body.group(0).count(';') < 400:
        s = s[:body.start()] + s[body.end():]
    s = re.sub(r'\b%s\b' % re.escape(stub), name, s)
    n += 1
open(out, 'w').write(s)
print(f"replaced {n} stub modules")
