"""Optional read-only smoke test. Supply the same config path and tags as probe.py cloud.
Python provides a TCP socket and JSON decoder to Lua without a hub. Only handshake
and query packets may leave the process. No settings or credentials are written.
"""
import json
import logging
import os
import socket
import subprocess
import sys
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import probe

LUA = """
local function rpc(cmd, arg)
  print(cmd .. " " .. arg)
  io.stdout:flush()
  return assert(io.read())
end
local function hex(s) return (s:gsub(".",function(c) return ("%02x"):format(c:byte()) end)) end
local function bytes(s) return (s:gsub("..",function(c) return string.char(tonumber(c,16)) end)) end
local key,cid,nonce = bytes(io.read()),io.read(),io.read()
package.loaded["st.utils.generate_uuid_v4"] = function() return nonce end
package.loaded["cosock.socket"] = {tcp=function() return {
  settimeout=function() end, connect=function() return true end, close=function() end,
  send=function(_,s) return tonumber(rpc("send",hex(s))) end,
  receive=function(_,n) return bytes(rpc("read",n)) end
} end}
package.loaded["st.json"] = {decode=function(s)
  if rpc("json", hex(s))=="matched" then return {cid=cid,dps={verified=true}} end
  return {}
end}
assert(require("transport").status({local_key=key,cid=cid}))
print("done")
"""


def main(config, gateway_tag, child_tag):
    logging.disable(logging.CRITICAL)
    cloud = probe.tuya.Cloud(configFile=config)
    cloud.use_old_device_list = False
    gw = probe.select(probe.result(cloud.getdevices(verbose=True)), gateway_tag)
    children = probe.result(cloud.cloudrequest(f"/v1.0/iot-03/devices/{gw['id']}/sub-devices"))
    child = probe.select(children, child_tag)
    endpoint = probe.discover()[gw["id"]]
    assert endpoint["version"] == "3.4" and probe.ipaddress.ip_address(endpoint["ip"]).is_private
    env = dict(os.environ, LUA_PATH="src/?.lua;../smartmi-air-circulator-fan/test/support/?.lua;;")
    with socket.create_connection((endpoint["ip"], 6668), timeout=6) as sock, subprocess.Popen(
            ["lua", "-e", LUA], text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env) as lua:
        try:
            def answer(value):
                print(value, file=lua.stdin, flush=True)
            answer(gw["local_key"].encode().hex())
            answer(child["node_id"])
            answer(uuid.uuid4())
            allowed = iter([3, 5, 16])
            for line in lua.stdout:
                cmd, _, value = line.strip().partition(" ")
                if cmd == "done":
                    return
                if cmd == "send":
                    frame = bytes.fromhex(value)
                    if int.from_bytes(frame[8:12], "big") != next(allowed):
                        raise ValueError("Unexpected outbound command")
                    sock.sendall(frame)
                    answer(len(frame))
                elif cmd == "read":
                    data = sock.recv(int(value), socket.MSG_WAITALL)
                    answer(data.hex())
                elif cmd == "json":
                    report = probe.child_report(json.loads(bytes.fromhex(value)), child["node_id"])
                    if report["status"] == "child_dps":
                        print("Verified CID, DP types:", report["types"])
                        answer("matched")
                    else:
                        answer("skip")
            raise RuntimeError("No verified child response")
        finally:
            lua.stdin.close()


if __name__ == "__main__":
    main(*sys.argv[1:])
