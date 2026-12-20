"""Generate deterministic wire fixtures locally with the existing TinyTuya oracle."""
from unittest.mock import patch
import hashlib
import hmac
import struct
import tinytuya as t
from tinytuya.core.crypto_helper import AESCipher
from tinytuya.core.message_helper import MessagePayload, TuyaMessage, pack_message

key = b"0123456789abcdef"
local = b"abcdefghijklmnop"
remote = b"ponmlkjihgfedcba"
gw = t.Device("gateway", "192.168.1.1", key.decode(), version=3.4)
child = t.Device("child", parent=gw, cid="node")
gw.local_nonce = local
gw.remote_nonce = remote


def emit(name, value):
    print(f'  {name} = "{value.hex()}",')


def response(cmd, payload):
    enc = AESCipher(gw.local_key).encrypt(payload, False)
    return pack_message(TuyaMessage(1, cmd, None, struct.pack(">I", 0) + enc, 0),
                        hmac_key=gw.local_key)


print("return {")
emit("start", gw._encode_message(MessagePayload(3, local)))
emit("reply", response(4, remote + hmac.digest(key, local, hashlib.sha256)))
emit("finish", gw._encode_message(MessagePayload(5, hmac.digest(key, remote, hashlib.sha256))))
gw._negotiate_session_key_generate_finalize()
with patch("time.time", return_value=1700000000):
    emit("query", child._encode_message(child.generate_payload(t.DP_QUERY)))
    emit("duration", child._encode_message(child.generate_payload(t.CONTROL, {"103": 500})))
    emit("trigger", child._encode_message(child.generate_payload(t.CONTROL, {"2": False})))
    emit("switchMode", child._encode_message(child.generate_payload(t.CONTROL, {"102": "switch"})))
    emit("offDuration", child._encode_message(child.generate_payload(t.CONTROL, {"118": 2000})))
emit("status", response(16, b'{"cid":"node","dps":{"1":true}}'))
print("}")
