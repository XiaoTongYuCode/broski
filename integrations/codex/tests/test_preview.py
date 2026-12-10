import json
import re
import sys
import unittest
from pathlib import Path

hooks = Path(__file__).resolve().parents[1] / "hooks"
sys.path.insert(0, str(hooks))
import preview


class PreviewTests(unittest.TestCase):
    def setUp(self):
        self.packets = []
        self.enabled = False
        self.event = dict(session_id="private session", tool_use_id="private call",
                          tool_name="mcp__cua_repl__js", tool_input={"code": "await tab.click('private')"})

    def request(self, packet):
        self.packets.append(packet)
        return {"screenshots": self.enabled}

    def fire(self, name, **extra):
        preview.handle(dict(self.event, hook_event_name=name, **extra), self.request)

    def test_routing(self):
        config = json.loads((hooks / "hooks.json").read_text())["hooks"]
        for name, kind in [("mcp__playwright__navigate", "browser"),
                           ("mcp__cua_repl__js", "computer"), ("browser_use", "browser")]:
            for phase in ("PreToolUse", "PostToolUse"):
                self.assertTrue(re.match(config[phase][0]["matcher"], name))
            self.assertEqual(preview.surface(dict(tool_name=name)), kind)
        self.fire("PreToolUse", tool_name="Bash", tool_input={"command": "browser"})
        self.assertFalse(self.packets)

    def test_pair_and_cleanup(self):
        self.fire("PreToolUse")
        self.fire("PostToolUse", tool_input={})
        self.fire("Interrupt")
        begin, end, stop = self.packets
        self.assertEqual(begin["surface"], "browser")
        self.assertEqual(begin["id"], end["id"])
        self.assertEqual(stop, dict(session=begin["session"], phase="stop"))
        self.assertNotIn("private", str(self.packets))

    def test_inline_image_only(self):
        self.assertEqual(preview.screenshot({"content": [
            {"type": "input_image", "image_url": "data:image/png;base64,AAAA"},
            {"type": "input_image", "image_url": "https://example.invalid/private"}
        ]}), "AAAA")
        self.assertEqual(preview.surface(dict(tool_name="mcp__node_repl__js",
                                             tool_input={"code": "await app.click(1)"})), "computer")

    def test_opt_in(self):
        result = {"content": [{"type": "text", "text": "private"}, {"type": "image", "data": "AAAA"}]}
        self.fire("PostToolUse", tool_response=result)
        self.assertNotIn("image", self.packets[-1])
        self.enabled = True
        self.fire("PostToolUse", tool_response={"result": result})
        self.assertEqual(self.packets[-1]["image"], "AAAA")
        self.assertNotIn("private", str(self.packets))
        result["content"][-1]["data"] = "x" * 1000001
        self.assertIsNone(preview.screenshot(result))
