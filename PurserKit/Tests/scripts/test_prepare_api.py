"""Tests of api/prepare.py: what it rewrites in the server's OpenAPI file, and what it leaves."""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "api"))

import answers  # noqa: E402
import prepare  # noqa: E402

NULL = {"type": "null"}
MONEY = [{"type": "number"}, {"type": "string", "pattern": "^-?[0-9.]+$"}]
THING = {"$ref": "#/components/schemas/Thing"}


def answer(schema: dict) -> dict:
    return {"responses": {"200": {"content": {"application/json": {"schema": schema}}}}}


class Schemas(unittest.TestCase):
    def check(self, before: dict, after: dict):
        self.assertEqual(prepare.prepare_schema(before), after)

    def test_a_value_or_null_is_an_optional_value(self):
        self.check(
            {"anyOf": [{"type": "string", "format": "date"}, NULL], "title": "Day"},
            {"type": ["string", "null"], "format": "date", "title": "Day"},
        )

    def test_a_property_that_may_be_null_is_not_required(self):
        self.check(
            {
                "type": "object",
                "properties": {"a": {"anyOf": [THING, NULL]}, "b": {"type": "string"}},
                "required": ["a", "b"],
            },
            {
                "type": "object",
                "properties": {"a": THING, "b": {"type": "string"}},
                "required": ["b"],
            },
        )

    def test_required_goes_when_nothing_is(self):
        before = {"properties": {"a": {"anyOf": [THING, NULL]}}, "required": ["a"]}
        self.check(before, {"properties": {"a": THING}})

    def test_a_default_of_null_says_nothing(self):
        self.check({"anyOf": [THING, NULL], "default": None}, THING)

    def test_number_or_string_is_a_string(self):
        self.check({"anyOf": MONEY, "title": "Amount"}, {"type": "string", "title": "Amount"})
        self.check({"anyOf": [*MONEY, NULL]}, {"type": ["string", "null"]})
        self.check({"anyOf": [{"anyOf": MONEY}, NULL]}, {"type": ["string", "null"]})

    def test_amounts_inside_lists_and_maps(self):
        self.check(
            {"type": "array", "items": {"anyOf": [*MONEY, NULL]}},
            {"type": "array", "items": {"type": ["string", "null"]}},
        )
        self.check(
            {"type": "object", "additionalProperties": {"anyOf": MONEY}},
            {"type": "object", "additionalProperties": {"type": "string"}},
        )

    def test_a_plain_number_stays_a_number(self):
        self.check({"type": "number"}, {"type": "number"})
        self.check({"anyOf": [{"type": "number"}, NULL]}, {"type": ["number", "null"]})

    def test_a_choice_between_strings_is_one_string(self):
        self.check(
            {"anyOf": [{"enum": ["1m", "1y"], "type": "string"}, {"const": "off", "type": "string"}]},
            {"type": "string", "enum": ["1m", "1y", "off"]},
        )
        self.check(
            {"anyOf": [{"format": "uuid", "type": "string"}, {"const": "x", "type": "string"}]},
            {"type": "string"},
        )

    def test_a_choice_between_other_things_stays(self):
        before = {"anyOf": [{"type": "string"}, THING, NULL]}
        self.check(before, {"anyOf": [{"type": "string"}, THING]})

    def test_a_constant_is_an_enumeration_of_one(self):
        self.check({"const": "page", "type": "string"}, {"enum": ["page"], "type": "string"})

    def test_positions_become_items(self):
        uuid = {"format": "uuid", "type": "string"}
        self.check(
            {"type": "array", "prefixItems": [uuid, uuid], "minItems": 2},
            {"type": "array", "items": uuid, "minItems": 2},
        )

    def test_a_property_may_have_the_name_of_a_keyword(self):
        properties = {"required": {"type": "string"}, "const": {"type": "string"}}
        self.check({"properties": properties}, {"properties": properties})


class Documents(unittest.TestCase):
    def prepare(self, paths: dict, schemas: dict | None = None) -> tuple[dict, dict]:
        for item in paths.values():
            for operation in item.values():
                operation.setdefault("operationId", "x")
        return prepare.prepare({"paths": paths, "components": {"schemas": schemas or {}}})

    def ids(self, *routes: tuple[str, str, str]) -> list[str]:
        paths: dict = {}
        for path, method, operation_id in routes:
            paths.setdefault(path, {})[method] = {"operationId": operation_id}
        prepared, _ = self.prepare(paths)
        return [prepared["paths"][path][method]["operationId"] for path, method, _ in routes]

    def test_the_path_and_method_leave_an_operation_id(self):
        self.assertEqual(
            self.ids(("/accounts/{account_id}", "get", "get_account_accounts__account_id__get")),
            ["get_account"],
        )

    def test_two_routes_of_one_name_keep_their_whole_ids(self):
        routes = [("/a", "post", "preview_a_post"), ("/b", "post", "preview_b_post")]
        self.assertEqual(self.ids(*routes), ["preview_a_post", "preview_b_post"])

    def test_an_id_that_fastapi_did_not_make_stays(self):
        self.assertEqual(self.ids(("/a", "get", "readAll")), ["readAll"])

    def test_an_answer_that_may_be_null_is_a_swift_optional(self):
        paths = {"/t": {"get": answer({"anyOf": [THING, NULL]})}}
        prepared, config = self.prepare(paths, {"Thing": {"type": "object"}})
        content = prepared["paths"]["/t"]["get"]["responses"]["200"]["content"]
        self.assertEqual(
            content["application/json"]["schema"], {"$ref": "#/components/schemas/NullableThing"}
        )
        self.assertEqual(prepared["components"]["schemas"]["NullableThing"], THING)
        self.assertEqual(
            config["typeOverrides"]["schemas"],
            {"NullableThing": "Swift.Optional<Components.Schemas.Thing>"},
        )

    def test_a_name_the_server_uses_is_not_taken(self):
        paths = {"/t": {"get": answer({"anyOf": [THING, NULL]})}}
        with self.assertRaises(ValueError):
            self.prepare(paths, {"Thing": {}, "NullableThing": {}})


KIND = {"type": "string", "enum": ["a", "b"]}


class NewerServers(unittest.TestCase):
    """What answers.py opens, and that requests stay as they are."""

    def test_a_listed_value_comes_with_the_string_it_came_as(self):
        self.assertEqual(
            answers.open_values({**KIND, "title": "Kind"}),
            {"anyOf": [KIND, {"type": "string"}], "title": "Kind"},
        )

    def test_a_listed_value_that_may_be_null_is_an_optional_property(self):
        before = {"properties": {"a": {**KIND, "type": ["string", "null"]}}}
        self.assertEqual(
            answers.open_values(before),
            {"properties": {"a": {"anyOf": [KIND, {"type": "string"}]}}},
        )
        with self.assertRaises(ValueError):
            answers.open_values({"items": before["properties"]["a"]})

    def test_a_listed_number_is_a_number(self):
        self.assertEqual(answers.open_values({"type": "integer", "enum": [1]}), {"type": "integer"})

    def test_a_union_comes_with_the_object_it_came_as(self):
        union = {"oneOf": [THING], "discriminator": {"propertyName": "kind"}}
        self.assertEqual(answers.open_values(union), {"anyOf": [union, {"type": "object"}]})

    def test_fields_may_be_added(self):
        self.assertEqual(
            answers.open_values({"properties": {}, "additionalProperties": False}),
            {"properties": {}},
        )

    def test_a_schema_both_use_is_there_twice(self):
        box = {"properties": {"kind": {"$ref": "#/components/schemas/Kind"}}}
        refer = {"$ref": "#/components/schemas/Box"}
        content = {"content": {"application/json": {"schema": refer}}}
        paths = {"/t": {"post": {"requestBody": content, "responses": {"200": content}}}}
        paths, schemas = answers.open_answers(paths, {"Kind": KIND, "Box": box, "Plain": {}})
        post = paths["/t"]["post"]
        self.assertEqual(post["responses"]["200"], content)
        self.assertEqual(
            post["requestBody"]["content"]["application/json"]["schema"],
            {"$ref": "#/components/schemas/Box-Input"},
        )
        self.assertEqual(schemas["Box"], box)
        self.assertEqual(
            schemas["Box-Input"], {"properties": {"kind": {"$ref": "#/components/schemas/Kind-Input"}}}
        )
        self.assertEqual(schemas["Kind"], {"anyOf": [KIND, {"type": "string"}]})
        self.assertEqual(schemas["Kind-Input"], KIND)


class ServerFile(unittest.TestCase):
    """The checked-in file, prepared."""

    @classmethod
    def setUpClass(cls):
        text = (ROOT / "api" / "openapi.json").read_text(encoding="utf-8")
        cls.before = json.loads(text)
        cls.after, _ = prepare.prepare(cls.before)
        cls.unchanged = cls.before == json.loads(text)

    def walk(self, node):
        if isinstance(node, dict):
            yield node
        for value in node.values() if isinstance(node, dict) else node:
            if isinstance(value, (dict, list)):
                yield from self.walk(value)

    def test_the_input_is_not_touched(self):
        self.assertTrue(self.unchanged)

    def test_no_null_and_no_number_or_string_is_left(self):
        for node in self.walk(self.after):
            options = node.get("anyOf")
            if isinstance(options, list):
                self.assertNotIn(NULL, options)
                self.assertNotIn("number", [option.get("type") for option in options])

    def used(self, *keys: str) -> list:
        """The parts of the operations under `keys`, and every schema they reach."""
        schemas = self.after["components"]["schemas"]
        parts = [
            operation.get(key, [])
            for item in self.after["paths"].values()
            for operation in item.values()
            for key in keys
        ]
        names = answers.reachable(answers.references(parts), schemas)
        return [parts, *(schemas[name] for name in names)]

    def test_every_answer_is_open(self):
        seen = 0
        # Which value or union is known, beside anything else.
        raw = ({"type": "string"}, {"type": "object"})
        known = set()
        for node in self.walk(self.used("responses")):
            self.assertIsNot(node.get("additionalProperties"), False)
            options = node.get("anyOf")
            if isinstance(options, list) and len(options) == 2 and options[1] in raw:
                known.add(id(options[0]))
            if isinstance(node.get("enum"), list) or isinstance(node.get("oneOf"), list):
                self.assertIn(id(node), known, node)
                seen += 1
        self.assertGreater(seen, 200)

    def test_no_request_is_open(self):
        for node in self.walk(self.used("parameters", "requestBody")):
            options = node.get("anyOf")
            if isinstance(options, list):
                self.assertFalse("enum" in options[0] and {"type": "string"} in options, node)

    def test_operation_ids_are_unique(self):
        ids = [
            operation["operationId"]
            for item in self.after["paths"].values()
            for operation in item.values()
        ]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertIn("list_accounts", ids)


if __name__ == "__main__":
    unittest.main()
