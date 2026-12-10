import sys
from lupa.lua51 import LuaRuntime
rt = LuaRuntime(unpack_returned_tuples=True)
root = sys.argv[1] if len(sys.argv) > 1 else "."
rt.globals().TEST_ROOT = root
# syntax check first
files = [l.strip() for l in open(f"{root}/DESniper/DESniper.toc") if l.strip().endswith(".lua")]
for f in files:
    res = rt.eval('function(p) local c, e = loadfile(p) return e end')(f"{root}/DESniper/{f}")
    print("syntax", f, "OK" if res is None else res)
# Record every read of an undefined global and every new global written,
# so typos in the addon show up here instead of in the game.
rt.execute("""
UNDEF_READ, NEW_GLOBAL = {}, {}
setmetatable(_G, {
  __index = function(_, k) UNDEF_READ[k] = (UNDEF_READ[k] or 0) + 1 return nil end,
  __newindex = function(t, k, v) NEW_GLOBAL[k] = true rawset(t, k, v) end,
})
""")
rt.execute(f'dofile("{root}/tests/run.lua")')
g = rt.globals()
print("undefined globals read:", sorted(str(k) for k in g.UNDEF_READ))
print("globals created:", sorted(str(k) for k in g.NEW_GLOBAL))
sys.exit(1 if rt.globals().TEST_FAILED else 0)
