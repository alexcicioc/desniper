"""Run tests/measure.lua (freshness, query and CPU numbers) under Lua 5.1.

Usage, from the repository root: python3 tests/measure.py
"""
from lupa.lua51 import LuaRuntime

LuaRuntime(unpack_returned_tuples=True).execute('dofile("tests/measure.lua")')
