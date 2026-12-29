"""Makes answers readable from a server newer than this release. Part of prepare.py.

A server serves the previous release's clients too, so the app meets values, kinds and fields that
its openapi.json does not have. The generator's types refuse those, and one of them would fail the
whole answer. In answers, and only there:

- an enumeration becomes `value1`, the known case or nil, beside `value2`, the string as it came;
- a union becomes `value1`, the known kind or nil, beside `value2`, the object as it came;
- an object may have fields this release does not know.

A request keeps the server's closed types, so it can only send what the server knows. A schema that
both use, and that differs, is there twice: `X` for answers and `X-Input` (Swift: XInput) for
requests, the names FastAPI uses when it splits a schema itself.
"""

from __future__ import annotations

REFERENCE = "#/components/schemas/"
# What a schema says about its value for a reader, rather than about its shape.
NOTES = ("title", "description", "default", "deprecated")


def with_raw(schema: dict, raw: dict) -> dict:
    """The schema as value1 and whatever came as value2, with the notes on the pair."""
    known = {key: value for key, value in schema.items() if key not in NOTES}
    notes = {key: schema[key] for key in NOTES if key in schema}
    return {"anyOf": [known, raw], **notes}


def open_values(schema, in_property: bool = False):
    """The schema, prepared already, as an answer has it."""
    if not isinstance(schema, dict):
        return schema
    after = dict(schema)
    if "properties" in after:
        after["properties"] = {
            name: open_values(value, in_property=True)
            for name, value in after["properties"].items()
        }
    for key in ("anyOf", "oneOf", "allOf"):
        if key in after:
            after[key] = [open_values(value) for value in after[key]]
    for key in ("items", "additionalProperties"):
        if key in after:
            after[key] = open_values(after[key])
    if after.get("additionalProperties") is False:
        del after["additionalProperties"]
    if "oneOf" in after:
        return with_raw(after, {"type": "object"})
    if "enum" not in after:
        return after
    if after["type"] == "integer":
        return {key: value for key, value in after.items() if key != "enum"}
    # A pair cannot be null itself. A property that may be null is optional already.
    if after["type"] != "string" and not in_property:
        raise ValueError(f"an enumeration that may be null, outside a property: {schema}")
    return with_raw({**after, "type": "string"}, {"type": "string"})


def references(node) -> set[str]:
    """The names of the schemas a part of the document refers to, a union's mapping included."""
    if isinstance(node, str):
        return {node.removeprefix(REFERENCE)} if node.startswith(REFERENCE) else set()
    if isinstance(node, dict):
        node = list(node.values())
    return set().union(*map(references, node)) if isinstance(node, list) else set()


def reachable(names: set[str], schemas: dict) -> set[str]:
    found: set[str] = set()
    while names:
        found |= names
        names = set().union(*(references(schemas[name]) for name in names)) - found
    return found


def renamed(node, names: dict[str, str]):
    """The node with its references to `names` changed."""
    if isinstance(node, str) and node.startswith(REFERENCE):
        name = node.removeprefix(REFERENCE)
        return REFERENCE + names.get(name, name)
    if isinstance(node, list):
        return [renamed(value, names) for value in node]
    if isinstance(node, dict):
        return {key: renamed(value, names) for key, value in node.items()}
    return node


def open_responses(node, in_response: bool = False):
    if isinstance(node, list):
        return [open_responses(value, in_response) for value in node]
    if not isinstance(node, dict):
        return node
    return {
        key: open_values(value)
        if in_response and key == "schema"
        else open_responses(value, in_response or key == "responses")
        for key, value in node.items()
    }


def open_answers(paths: dict, schemas: dict) -> tuple[dict, dict]:
    """The document's paths and schemas, with every answer open and every request as it was."""
    operations = [operation for item in paths.values() for operation in item.values()]
    answered = reachable(references([o.get("responses", {}) for o in operations]), schemas)
    sent = reachable(
        references([[o.get("parameters", []), o.get("requestBody", {})] for o in operations]),
        schemas,
    )
    opened = {name: open_values(schemas[name]) for name in answered}
    differ = {name for name in answered if opened[name] != schemas[name]}
    split = {name for name in answered & sent if reachable({name}, schemas) & differ}
    names = {name: f"{name}-Input" for name in sorted(split)}
    if taken := set(names.values()) & schemas.keys():
        raise ValueError(f"the server has a schema of this name already: {sorted(taken)}")

    after = {
        name: opened[name] if name in answered else renamed(schema, names)
        for name, schema in schemas.items()
    }
    after |= {new: renamed(schemas[name], names) for name, new in names.items()}
    paths = {
        path: {
            method: {
                key: value if key == "responses" else renamed(value, names)
                for key, value in operation.items()
            }
            for method, operation in item.items()
        }
        for path, item in paths.items()
    }
    return open_responses(paths), after
