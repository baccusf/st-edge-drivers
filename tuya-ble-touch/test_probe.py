import json
import unittest
from argparse import Namespace
from types import SimpleNamespace
from unittest.mock import patch

import probe


class ProbeTests(unittest.TestCase):
    gateway = {"id": "gateway-id", "key": "0123456789abcdef"}
    child = {"id": "child-id", "gateway_id": "gateway-id", "node_id": "ble-node"}

    def test_inventory_redacts(self):
        output = json.dumps(probe.inventory([self.gateway, self.child]))
        for value in (*self.gateway.values(), *self.child.values()):
            self.assertNotIn(value, output)
        self.assertEqual(probe.select([self.child], probe.tag("child-id")), self.child)

    def test_real_tinytuya_query_payloads_without_network(self):
        for version, command in [("3.3", 10), ("3.4", 16), ("3.5", 16)]:
            with self.subTest(version=version), patch.object(
                    probe.tuya.Device, "_send_receive",
                    return_value={"cid": "ble-node", "dps": {"1": True}}) as send:
                report = probe.lan_probe(self.gateway, self.child, "192.168.0.2", version)
                self.assertEqual(report["status"], "child_dps")
                send.assert_called_once()
                payload = send.call_args.args[0]
                self.assertEqual(payload.cmd, command)
                body = json.loads(payload.payload)
                self.assertEqual(body.pop("cid"), "ble-node")
                self.assertEqual(set(body), {"t"} if version == "3.3" else set())

    def test_unconfirmed_responses(self):
        for reply in (None, {"Err": "901"}, {"dps": {"1": True}},
                      {"cid": "other", "dps": {"1": True}},
                      {"cid": "n", "data": {"cid": "other", "dps": {"1": True}}},
                      {"cid": "n", "dps": {}}, {"cid": "n", "dps": {"x": 1}}):
            self.assertNotEqual(probe.child_report(reply, "n")["status"], "child_dps")

    def test_nested_report_excludes_values(self):
        reply = {"data": {"cid": "n", "dps": {"101": 42}}}
        self.assertEqual(probe.child_report(reply, "n"),
                         {"status": "child_dps", "types": {"101": "int"}})

    @patch("probe.tuya.Device")
    def test_invalid_inputs_do_not_connect(self, device):
        for child in ({"id": "x"}, dict(self.child, gateway_id="other")):
            with self.assertRaises(probe.ProbeError):
                probe.lan_probe(self.gateway, child, "192.168.0.2", "3.4")
        device.assert_not_called()

    @patch("probe.tuya.Cloud")
    def test_cloud_hierarchy_and_schema(self, factory):
        cloud = factory.return_value
        cloud.getdevices.return_value = {"success": True, "result": [self.gateway]}
        spec = {"functions": [{"dp_id": 1, "code": "time", "values": '{"scale":1}'}],
                "status": [{"dpId": 1, "code": "time"}, {"dpId": 2, "code": "battery"}]}
        cloud.cloudrequest.side_effect = [{"success": True, "result": item}
                                          for item in ([self.child], spec)]
        report = probe.cloud_report(Namespace(config="test", gateway=probe.tag("gateway-id"),
                                              child=probe.tag("child-id"), lan=False))
        time, battery = report["schema"]
        self.assertTrue(time["functions"] and time["status"])
        self.assertFalse(battery["functions"])
        self.assertEqual(time["values"], '{"scale":1}')
        self.assertEqual([c.kwargs["action"] for c in cloud.cloudrequest.call_args_list],
                         ["GET", "GET"])

    @patch("probe.scanner.devices")
    def test_discovery_is_broadcast_only(self, scan):
        scan.return_value = {"gateway-id": {"version": 3.4, "ip": "192.168.0.2"}}
        report = probe.run(Namespace(mode="scan"))
        self.assertEqual(report, [{"tag": probe.tag("gateway-id"), "version": "3.4"}])
        self.assertFalse(scan.call_args.kwargs["poll"])
        self.assertFalse(scan.call_args.kwargs["forcescan"])

    @patch("probe.tuya.Cloud")
    def test_full_model_only_for_linked_child(self, factory):
        cloud = factory.return_value
        cloud.getdevices.return_value = {"success": True, "result": [self.gateway]}
        prop = {"abilityId": 103, "code": "touch_time_1", "accessMode": "rw",
                "typeSpec": {"min": 100, "max": 10000, "step": 100, "unit": "ms"}}
        model = {"services": [{"properties": [prop]}]}
        cloud.cloudrequest.side_effect = [
            {"success": True, "result": []},
            {"success": True, "result": [self.child]},
            {"success": True, "result": {"model": json.dumps(model)}}]
        args = Namespace(config="test", gateway=probe.tag("gateway-id"),
                         child=probe.tag("child-id"), model=True, lan=False)
        with self.assertRaises(probe.ProbeError):
            probe.cloud_report(args)
        cloud.cloudrequest.assert_called_once()
        self.assertEqual(probe.cloud_report(args), [prop])
        cloud.cloudrequest.assert_called_with("/v2.0/cloud/thing/child-id/model", action="GET")

    def test_duration_payload_never_includes_trigger(self):
        gateway = probe.tuya.Device("gw", "192.168.0.2", self.gateway["key"], version=3.4)
        child = probe.tuya.Device("child", parent=gateway, cid="node")
        for duration in (600, 500):
            packet = child.generate_payload(probe.tuya.CONTROL, {"103": duration})
            self.assertEqual(packet.cmd, 13)
            body = json.loads(packet.payload)
            self.assertNotIn("dps", body)
            self.assertEqual(body["data"], {"cid": "node", "ctype": 0, "dps": {"103": duration}})

    @patch("probe.discover", return_value={})
    @patch("probe.tuya.Device")
    def test_missing_gateway_never_guesses(self, device, discover):
        with self.assertRaises(probe.ProbeError):
            probe.query_endpoint(self.gateway, self.child, Namespace(ip=None, version=None))
        device.assert_not_called()

    def test_expired_cloud(self):
        with self.assertRaisesRegex(probe.ProbeError, "28841002"):
            probe.result({"success": False, "code": 28841002})

    @patch("probe.shared_devices")
    def test_shared_gateway_missing_key_and_child_schema(self, devices):
        switch = SimpleNamespace(type="Boolean", values="{}")
        child = SimpleNamespace(**self.child, local_key="private-key", online=True,
                                local_strategy={2: {"status_code": "switch_2"}},
                                function={"switch_2": switch}, status_range={"switch_2": switch})
        devices.return_value = [SimpleNamespace(id="gateway-id", sub=True), child]
        args = Namespace(mode="shared", device=None)
        rows = probe.run(args)
        self.assertFalse(rows[0]["has_key"])
        self.assertTrue(rows[1]["has_node"])
        args.device = probe.tag(child.id)
        report = probe.run(args)
        self.assertEqual(report["schema"], [
            {"dp": 2, "code": "switch_2", "status": True, "functions": True,
             "type": "Boolean", "values": "{}"}])
        for value in (child.local_key, child.node_id, child.id):
            self.assertNotIn(value, json.dumps([rows, report]))


if __name__ == "__main__":
    unittest.main()
