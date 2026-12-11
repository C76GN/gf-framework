#!/usr/bin/env python3
"""通过独立输入和临时输出树验证 API、文档与其他维护生成器的行为。"""

from __future__ import annotations

import contextlib
import io
import json
import os
import re
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[3]
TOOLS_ROOT = ROOT / "tools"
if str(TOOLS_ROOT) not in sys.path:
	sys.path.insert(0, str(TOOLS_ROOT))

import check_docs_quality
import build_gf_ai_developer_kit
import generate_ai_api
import generate_api_coverage_matrix
import generate_api_reference
import generated_output_transaction
import gdscript_api_parser
import gf_api_owners
import gf_maintenance
from gf_workspace_snapshot import WorkspaceSnapshot


def api_docs(visibility: str, description: str = "") -> gdscript_api_parser.ApiDocs:
	"""从可见性和可选正文构造测试用 ApiDocs，以便单独验证生成器对文档的处理。"""
	return gdscript_api_parser.ApiDocs(
		description=[description] if description else [],
		tags={"api": [visibility]} if visibility else {},
	)


class GdscriptDeclarationParsingTests(unittest.TestCase):
	def test_top_level_extends_preserves_quoted_paths_and_inner_type_suffixes(self) -> None:
		for inheritance in ('"res://base.gd"', "'res://base.gd'.Handle", '"res://base#variant.gd"'):
			with self.subTest(inheritance=inheritance):
				source = (
					"## Public owner.\n## @api public\nclass_name GFInheritanceFixture\n"
					f"extends {inheritance} # Ignore a trailing comment: extends Ghost\n"
				)
				parsed = gdscript_api_parser.parse_gdscript_source(source, "addons/gf/inheritance.gd")
				self.assertEqual(parsed.extends, inheritance)
				self.assertEqual(parsed.to_api_class().extends, inheritance)

	def test_recursive_class_extends_preserves_literal_values_without_fake_declarations(self) -> None:
		source = '''## Public owner.
## @api public
class_name GFInheritanceFixture
extends RefCounted
const EXAMPLE = """
class Ghost extends "res://ghost.gd":
extends "res://fake_owner.gd"
"""

## Public nested type.
## @api public
class Handle extends "res://base#variant.gd": # A comment cannot change the base.
	## A declaration-shaped annotation argument remains a string.
	## @api public
	@export_enum("class Ghost extends Resource:", "Real") var selection: String = "Real"
	const NESTED_EXAMPLE = """
	class Ghost extends "res://ghost.gd":
	"""
	## Public recursive type.
	## @api public
	class Detail extends 'res://detail.gd'.Handle: # res://fake.gd:
		pass
	class DefaultBase:
		pass
	class NativeBase extends Resource:
		pass
	class NamedBase extends Existing.Handle:
		pass
'''
		parsed = gdscript_api_parser.parse_gdscript_source(source, "addons/gf/inheritance.gd")
		self.assertEqual(parsed.extends, "RefCounted")
		self.assertEqual([item.name for item in parsed.inner_classes], ["Handle"])
		handle = parsed.inner_classes[0]
		self.assertEqual(handle.extends, '"res://base#variant.gd"')
		self.assertEqual([item.name for item in handle.inner_classes], ["Detail", "DefaultBase", "NativeBase", "NamedBase"])
		self.assertEqual(
			[item.extends for item in handle.inner_classes],
			["'res://detail.gd'.Handle", "", "Resource", "Existing.Handle"],
		)
		self.assertEqual(handle.inner_classes[0].owner, "GFInheritanceFixture.Handle")
		self.assertEqual([item.name for item in handle.properties], ["selection"])

	def test_inline_export_annotation_cannot_supply_a_fake_var_declaration(self) -> None:
		source = '''## Public owner.
## @api public
class_name GFInlineAnnotation
extends Resource

## Selected mode.
## @api public
@export_enum("a var ghost", "b") var mode: String = "b"

## Public inner resource.
## @api public
class Detail extends Resource:
	## Selected mode.
	## @api public
	@export_enum("a var ghost", "b") var mode: String = "b"
'''
		parsed = gdscript_api_parser.parse_gdscript_source(source, "addons/gf/inline.gd", "kernel")
		for owner in (parsed, parsed.inner_classes[0]):
			self.assertEqual([member.name for member in owner.properties], ["mode"])
			self.assertEqual(owner.properties[0].decorators, ['@export_enum("a var ghost", "b")'])
			self.assertEqual(owner.properties[0].signature, 'var mode: String = "b"')

	def test_schema_requires_named_nonempty_canonical_body(self) -> None:
		for schema in ("return {", "return:", ": Dictionary"):
			with self.subTest(schema=schema):
				with self.assertRaisesRegex(ValueError, "schema"):
					gdscript_api_parser.parse_docs(["@schema " + schema])
		docs = gdscript_api_parser.parse_docs([
			"Serialize state.",
			'@schema return: {"type": "Dictionary", "additional_properties": true}',
		])
		self.assertEqual(docs.description, ["Serialize state."])
		name, body = gdscript_api_parser.split_named_value(docs.tags["schema"][0])
		self.assertEqual(name, "return")
		self.assertEqual(json.loads(body), {"type": "Dictionary", "additional_properties": True})

	def test_explicit_autoload_owner_docs_bind_to_classless_script(self) -> None:
		parsed = gdscript_api_parser.parse_gdscript_source(
			'''## Global entry point.
## @api public
## @api_owner autoload Gf
## @since 1.0.0
extends Node

## Runs the entry point.
## @api public
func run() -> void:
	pass
''',
			"addons/gf/kernel/core/gf.gd",
			"kernel",
		)
		self.assertEqual(parsed.api_owner_kind, "autoload")
		self.assertEqual(parsed.api_owner_name, "Gf")
		self.assertEqual(parsed.docs.description, ["Global entry point."])
		self.assertEqual(parsed.docs.tags["since"], ["1.0.0"])
		self.assertEqual([member.name for member in parsed.methods], ["run"])
		self.assertIsNone(parsed.to_api_class())

	def test_explicit_owner_rejects_invalid_shape_and_class_name_conflict(self) -> None:
		with self.assertRaisesRegex(ValueError, "<kind> <name>"):
			gdscript_api_parser.parse_gdscript_source(
				"## @api_owner autoload\nextends Node\n",
				"addons/gf/broken.gd",
			)
		with self.assertRaisesRegex(ValueError, "both class_name and @api_owner"):
			gdscript_api_parser.parse_gdscript_source(
				"## @api_owner autoload Gf\nextends Node\nclass_name Broken\n",
				"addons/gf/broken.gd",
			)
		with self.assertRaisesRegex(ValueError, "both class_name and @api_owner"):
			gdscript_api_parser.parse_gdscript_source(
				"## @api_owner autoload Gf\nclass_name Broken\nextends Node\n",
				"addons/gf/broken.gd",
			)
		with self.assertRaisesRegex(ValueError, "<kind> <name>"):
			gdscript_api_parser.parse_gdscript_source(
				"## @api_owner spaceship\nclass_name Broken\nextends Node\n",
				"addons/gf/broken.gd",
			)

	def test_multiline_signals_are_collected_without_string_or_comment_parentheses(self) -> None:
		source = '''
## Public surface.
## @api public
class_name ParserFixture

# A comment containing a fake triple delimiter: """
## Emitted after parsing.
## @api public
signal parsed(
	value: String = ")",
	count: int = 1 # This comment must not close the declaration: )
)

class Inner:
	## Inner signal.
	## @api public
	signal changed(
		message: String = "(",
		ok: bool = true
	)
'''
		parsed = gdscript_api_parser.parse_gdscript_source(
			source,
			"addons/gf/parser_fixture.gd",
		)
		self.assertEqual([item.name for item in parsed.signals], ["parsed"])
		self.assertEqual(
			parsed.signals[0].signature,
			'signal parsed( value: String = ")", count: int = 1 )',
		)
		self.assertEqual(len(parsed.inner_classes), 1)
		self.assertEqual(parsed.inner_classes[0].signals[0].name, "changed")
		self.assertTrue(parsed.inner_classes[0].signals[0].signature.endswith(" )"))

	def test_multiline_string_contents_never_become_api_declarations(self) -> None:
		source = '''
## Public surface.
## @api public
class_name ParserFixture

const EXAMPLE = """
## @api public
signal fake(value: int)
"""

## Real signal.
## @api public
signal real(value: int)
'''
		parsed = gdscript_api_parser.parse_gdscript_source(
			source,
			"addons/gf/parser_fixture.gd",
		)
		self.assertEqual([item.name for item in parsed.signals], ["real"])

	def test_unclosed_callable_declaration_fails_closed(self) -> None:
		with self.assertRaisesRegex(ValueError, "Unclosed signal declaration"):
			gdscript_api_parser.parse_gdscript_source(
				"class_name Broken\nsignal broken(\n\tvalue: int\n",
				"addons/gf/broken.gd",
			)

	def test_multiline_data_declarations_ignore_literal_and_comment_delimiters(self) -> None:
		source = '''
## Public surface.
## @api public
class_name DataDeclarationFixture

## Public defaults.
## @api public
const DEFAULTS: Array[String] = [
	"]",
	"```",
	"# not a comment",
]

## Public exported values.
## @api public
@export var values: PackedInt32Array = PackedInt32Array([
	1, # This comment must not close the declaration: ])
	2,
])

## Public enum.
## @api public
enum Mode {
	FIRST = 0, # This comment must not close the declaration: }
	SECOND = 1,
}

## Declaration after every multiline form.
## @api public
func next_value() -> int:
	return 2

## Public inner fixture.
## @api public
class Inner:
	## Inner defaults.
	## @api public
	const INNER_DEFAULTS: Array[int] = [
		1,
		2,
	]
'''
		parsed = gdscript_api_parser.parse_gdscript_source(
			source,
			"addons/gf/data_declaration_fixture.gd",
		)
		self.assertEqual([item.name for item in parsed.constants], ["DEFAULTS"])
		self.assertIn('"```"', parsed.constants[0].signature)
		self.assertTrue(parsed.constants[0].signature.rstrip().endswith("]"))
		self.assertEqual([item.name for item in parsed.properties], ["values"])
		self.assertIn("2,", parsed.properties[0].signature)
		self.assertTrue(parsed.properties[0].signature.rstrip().endswith("])"))
		self.assertEqual([item.name for item in parsed.enums], ["Mode"])
		self.assertIn("SECOND = 1", parsed.enums[0].signature)
		self.assertTrue(parsed.enums[0].signature.rstrip().endswith("}"))
		self.assertEqual([item.name for item in parsed.methods], ["next_value"])
		self.assertEqual(len(parsed.inner_classes), 1)
		self.assertIn("2,", parsed.inner_classes[0].constants[0].signature)
		self.assertTrue(parsed.inner_classes[0].constants[0].signature.rstrip().endswith("]"))
		api_class = parsed.to_api_class()
		self.assertIsNotNone(api_class)
		catalog_xml = generate_api_reference.render_class_xml(api_class)
		reference_markdown = generate_api_reference.render_reference_class_page(api_class)
		self.assertIn(parsed.constants[0].signature, catalog_xml)
		self.assertIn(parsed.properties[0].signature, catalog_xml)
		self.assertIn(parsed.enums[0].signature, reference_markdown)

	def test_unclosed_data_declaration_fails_closed(self) -> None:
		with self.assertRaisesRegex(ValueError, "Unclosed const declaration"):
			gdscript_api_parser.parse_gdscript_source(
				"class_name Broken\nconst VALUES: Array[int] = [\n\t1,\n",
				"addons/gf/broken_data.gd",
			)

	def test_property_signatures_preserve_empty_string_literals(self) -> None:
		source = '''
## Public surface.
## @api public
class_name EmptyStringFixture

## Empty String default.
## @api public
var text: String = ""

## Empty StringName default.
## @api public
var identifier: StringName = &""

## Non-empty String default.
## @api public
var label: String = "BTNode"

## Non-empty StringName default.
## @api public
var preset: StringName = &"overlay"

## NodePath default.
## @api public
var target_path: NodePath = ^"Root/Child"

## String container default.
## @api public
var extensions: PackedStringArray = PackedStringArray(["tres", "res"])

## Literal hash default.
## @api public
var fragment: String = "#value" # The trailing comment is not part of the signature.

## Public inner fixture.
## @api public
class Inner:
	## Empty inner StringName default.
	## @api public
	var identifier: StringName = &""
'''
		parsed = gdscript_api_parser.parse_gdscript_source(
			source,
			"addons/gf/empty_string_fixture.gd",
		)
		self.assertEqual(
			[item.signature for item in parsed.properties],
			[
				'var text: String = ""',
				'var identifier: StringName = &""',
				'var label: String = "BTNode"',
				'var preset: StringName = &"overlay"',
				'var target_path: NodePath = ^"Root/Child"',
				'var extensions: PackedStringArray = PackedStringArray(["tres", "res"])',
				'var fragment: String = "#value"',
			],
		)
		self.assertEqual(len(parsed.inner_classes), 1)
		self.assertEqual(
			parsed.inner_classes[0].properties[0].signature,
			'var identifier: StringName = &""',
		)


def documented_data_member_spacing_issues(source: str, path: str = "fixture.gd") -> list[str]:
	"""Check documented data members, including properties with accessor bodies."""
	lines = source.splitlines()
	structural_lines, starts_in_multiline = gdscript_api_parser.scan_gdscript_structure(lines)
	issues: list[str] = []

	def block_end(start: int, limit: int, indent: int) -> tuple[int, int]:
		# 最后一个占用行包含字面量内容，排除结尾分隔空行。
		last_occupied = start - 1
		index = start
		while index < limit:
			if not starts_in_multiline[index] and lines[index].strip():
				if gdscript_api_parser.get_indent_level(lines[index]) <= indent:
					break
			if lines[index].strip():
				last_occupied = index
			index += 1
		return index, last_occupied

	def visit_scope(start: int, limit: int, indent: int) -> None:
		documented = False
		index = start
		while index < limit:
			raw = lines[index]
			structural = structural_lines[index].strip()
			if starts_in_multiline[index] or not raw.strip():
				index += 1
				continue
			if gdscript_api_parser.get_indent_level(raw) != indent:
				index += 1
				continue
			if raw.lstrip().startswith("##"):
				documented = True
				index += 1
				continue
			if re.match(r"(?:static\s+)?func\s+", structural):
				_, signature_end = gdscript_api_parser.collect_callable_signature(lines, index, "function")
				index, _ = block_end(signature_end, limit, indent)
				documented = False
				continue
			if re.match(r"class\s+", structural):
				_, signature_end = gdscript_api_parser.collect_data_signature(lines, index, "class")
				class_end, _ = block_end(signature_end, limit, indent)
				child_indents = [
					gdscript_api_parser.get_indent_level(lines[child])
					for child in range(signature_end, class_end)
					if lines[child].strip() and not starts_in_multiline[child]
				]
				if child_indents:
					visit_scope(signature_end, class_end, min(child_indents))
				index = class_end
				documented = False
				continue

			match = re.match(r"(?:static\s+)?(var|const|signal|enum)\s+(\w+)", structural)
			if match is None and structural.startswith("@"):
				match = re.search(r"\b(var)\s+(\w+)", structural)
				if match is None:
					_, index = gdscript_api_parser.collect_data_signature(lines, index, "annotation")
					continue
			if match is None:
				documented = False
				index += 1
				continue

			kind, name = match.groups()
			declaration_line = index + 1
			if kind == "signal":
				_, signature_end = gdscript_api_parser.collect_callable_signature(lines, index, kind)
			elif kind == "enum":
				_, signature_end = gdscript_api_parser.collect_block_signature(lines, index, limit)
			else:
				_, signature_end = gdscript_api_parser.collect_data_signature(lines, index, kind, limit=limit)
			last_occupied = signature_end - 1
			index = signature_end
			if kind in {"var", "const"}:
				index, last_occupied = block_end(signature_end, limit, indent)
			if documented and last_occupied + 1 < len(lines) and lines[last_occupied + 1].strip():
				issues.append(
					f"{path}:{declaration_line} documented {kind} {name} requires a blank line "
					f"after its complete declaration (line {last_occupied + 1})"
				)
			documented = False

	visit_scope(0, len(lines), 0)
	return issues


class DocumentedDataMemberSpacingTests(unittest.TestCase):
	def test_reports_adjacent_documented_data_members_at_complete_declaration_end(self) -> None:
		for declaration in (
			"var _value: int = 1",
			"static var _value: int = 1",
			"@export_storage var _value: int = 1",
			"@export_range(0, 2)\nvar _value: int = 1",
			'const _VALUE: Array[String] = [\n\t"]", # ignored delimiter ]\n\t"#",\n]',
			'signal _changed(\n\tvalue: String = ")"\n)',
			"enum _Mode {\n\tFIRST, # ignored delimiter }\n\tSECOND,\n}",
		):
			with self.subTest(declaration=declaration):
				source = "## Member documentation.\n" + declaration + "\n## Next member.\nvar _next: int\n"
				self.assertEqual(len(documented_data_member_spacing_issues(source)), 1)
				separated = source.replace("\n## Next member.", "\n\n## Next member.")
				self.assertEqual(documented_data_member_spacing_issues(separated), [])

	def test_classless_nested_members_and_setters_use_the_full_property_block(self) -> None:
		source = '''extends RefCounted

class _Outer:
	class _Inner:
		## Backing property.
		var _value: int = 0:
			set(value):
				_value = value
			get:
				return _value
		## Next member.
		static var _next: int = 0
'''
		issues = documented_data_member_spacing_issues(source)
		self.assertEqual(len(issues), 1)
		self.assertIn("documented var _value", issues[0])
		self.assertIn("(line 10)", issues[0])
		self.assertEqual(
			documented_data_member_spacing_issues(source.replace("\t\t## Next member.", "\n\t\t## Next member.")),
			[],
		)

	def test_ignores_strings_local_variables_and_undocumented_members(self) -> None:
		source = '\n'.join([
			'extends RefCounted',
			'const SAMPLE = """',
			'## Fake declaration.',
			'var fake = 1',
			'## Another fake.',
			'var fake_again = 2',
			'"""',
			'var undocumented = 1',
			'var also_undocumented = 2',
			'func work() -> void:',
			'\t## Local variables are outside the member rule.',
			'\tvar local = 1',
			'\tvar next_local = 2',
			'\tprint(local + next_local)',
			'## Last member at EOF needs no extra blank line.',
			'var _last: int = 0',
		])
		self.assertEqual(documented_data_member_spacing_issues(source), [])
		with_documented_literal = source.replace('const SAMPLE', '## Literal sample.\nconst SAMPLE')
		issues = documented_data_member_spacing_issues(with_documented_literal)
		self.assertEqual(len(issues), 1)
		self.assertIn("documented const SAMPLE", issues[0])

	def test_framework_documented_data_members_have_a_blank_line(self) -> None:
		paths = sorted(
			path for path in (ROOT / "addons/gf").rglob("*")
			if path.is_file() and (path.suffix == ".gd" or path.name.endswith(".gd.txt"))
		)
		self.assertTrue(paths)
		issues = [
			issue
			for path in paths
			for issue in documented_data_member_spacing_issues(
				path.read_text(encoding="utf-8"), path.relative_to(ROOT).as_posix()
			)
		]
		self.assertEqual(issues, [], "Documented members need a blank line:\n" + "\n".join(issues))


class PrivateApiDocumentationTests(unittest.TestCase):
	SOURCE = '''## Public fixture.
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since 3.17.0
class_name PrivateDocumentationFixture
extends RefCounted

## Private maintenance note.
## [br]
## @api private
const _CACHE_LIMIT: int = 2

## Private maintenance note.
## [br]
## @api private
var _cached_value: int = 0

## Private maintenance note.
## [br]
## @api private
func _rebuild_cache(value: int) -> int:
	return value

## Returns the value.
## [br]
## @api public
## [br]
## @return: Current value.
func read_value() -> int:
	return _cached_value

## Allows subclasses to normalize the value.
## [br]
## @api protected
## [br]
## @param value: Input value.
## [br]
## @return: Normalized value.
func _normalize_value(value: int) -> int:
	return value

## Public detail.
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since 3.17.0
class Detail:
	## Current value.
	## [br]
	## @api public
	var value: int = 0

	## Private maintenance note.
	## [br]
	## @api private
	const _INNER_LIMIT: int = 1

	## Private maintenance note.
	## [br]
	## @api private
	var _inner_cache: int = 0

	## Private maintenance note.
	## [br]
	## @api private
	func _clear_inner_cache() -> void:
		_inner_cache = 0

## Private maintenance note.
## [br]
## @api private
class _CacheEntry:
	## Private maintenance note.
	## [br]
	## @api private
	var _entry_value: int = 0
'''

	def parse_fixture(self, source: str = "") -> gdscript_api_parser.ApiScript:
		return gdscript_api_parser.parse_gdscript_source(
			source or self.SOURCE,
			"addons/gf/kernel/core/private_documentation_fixture.gd",
			"kernel",
		)

	def public_owners(self, script: gdscript_api_parser.ApiScript) -> list[gf_api_owners.ApiOwner]:
		return [
			gf_api_owners.ApiOwner(owner.kind, owner.name, owner.script, "gf.kernel")
			for owner in gf_api_owners.select_api_owners([script], ())
		]

	def test_private_members_are_parsed_but_excluded_from_public_products(self) -> None:
		script = self.parse_fixture()
		detail, cache_entry = script.inner_classes
		private_members = [
			*script.constants,
			*script.properties,
			script.methods[0],
			*detail.constants,
			detail.properties[1],
			*detail.methods,
			*cache_entry.properties,
		]
		self.assertEqual([member.name for member in private_members], [
			"_CACHE_LIMIT", "_cached_value", "_rebuild_cache", "_INNER_LIMIT",
			"_inner_cache", "_clear_inner_cache", "_entry_value",
		])
		for member in [*private_members, cache_entry]:
			self.assertEqual(gdscript_api_parser.visibility_of(member.docs), "private")
			self.assertEqual(member.docs.description, ["Private maintenance note."])

		owners = self.public_owners(script)
		self.assertEqual(len(owners), 1)
		public_script = owners[0].script
		self.assertEqual([method.name for method in public_script.methods], ["read_value", "_normalize_value"])
		self.assertEqual(public_script.constants, [])
		self.assertEqual(public_script.properties, [])
		self.assertEqual([inner.name for inner in public_script.inner_classes], ["Detail"])
		self.assertEqual([member.name for member in public_script.inner_classes[0].properties], ["value"])
		self.assertEqual(public_script.inner_classes[0].constants, [])
		self.assertEqual(public_script.inner_classes[0].methods, [])
		self.assertEqual(len(script.methods), 3)
		self.assertEqual(len(script.inner_classes), 2)
		self.assertEqual(len(detail.properties), 2)

		classes = generate_api_reference.api_classes_from_owners(owners)
		catalog = generate_api_reference.render_catalog_files(classes, ROOT / "addons/gf")
		reference = generate_api_reference.render_reference_files(classes, catalog["index.xml"])
		ai_outputs = generate_ai_api.render_outputs(owners, ROOT / "addons/gf")
		for product, files in (("catalog", catalog), ("reference", reference), ("AI", ai_outputs)):
			with self.subTest(product=product):
				text = "\n".join(files.values())
				for token in ["Private maintenance note.", "_CacheEntry", *(member.name for member in private_members)]:
					self.assertNotIn(token, text)
				self.assertIn("read_value", text)
				self.assertIn("_normalize_value", text)

	def test_private_documentation_edits_preserve_public_semantic_digests(self) -> None:
		original = self.parse_fixture()
		changed = self.parse_fixture(self.SOURCE.replace(
			"Private maintenance note.", "Revised private maintenance note.",
		).replace(
			"## Revised private maintenance note.",
			"## Revised private maintenance note.\n## Additional implementation constraint.",
			1,
		))
		self.assertNotEqual(original.constants[0].docs.description, changed.constants[0].docs.description)
		self.assertNotEqual(original.methods[1].line, changed.methods[1].line)
		catalog_digests: list[str] = []
		ai_payloads: list[dict] = []
		for script in (original, changed):
			owners = self.public_owners(script)
			classes = generate_api_reference.api_classes_from_owners(owners)
			catalog = generate_api_reference.render_catalog_files(classes, ROOT / "addons/gf")
			catalog_digests.append(generate_api_reference.ET.fromstring(catalog["index.xml"]).get("sourceDigest", ""))
			ai_payloads.append(json.loads(generate_ai_api.render_outputs(owners, ROOT / "addons/gf")["api.json"]))
		self.assertTrue(catalog_digests[0])
		self.assertEqual(catalog_digests[0], catalog_digests[1])
		self.assertEqual(ai_payloads[0]["source_digest"], ai_payloads[1]["source_digest"])
		self.assertNotEqual(ai_payloads[0]["location_digest"], ai_payloads[1]["location_digest"])

	def test_private_class_and_classless_members_do_not_create_public_owners(self) -> None:
		private_class = self.parse_fixture(self.SOURCE.replace("@api public", "@api private", 1))
		self.assertEqual(self.public_owners(private_class), [])
		classless = gdscript_api_parser.parse_gdscript_source(
			'''# Classless maintenance helper.
extends RefCounted
## Keeps the cache local to this helper.
## [br]
## @api private
func _rebuild_cache() -> void:
	pass
''',
			"addons/gf/kernel/core/private_helper.gd",
		)
		self.assertEqual([member.name for member in classless.methods], ["_rebuild_cache"])
		self.assertEqual(gf_api_owners.select_api_owners([classless], ()), [])

	def test_private_file_docs_do_not_bind_to_extends_or_grant_an_owner(self) -> None:
		script = gdscript_api_parser.parse_gdscript_source(
			"## Private script note.\n## @api private\nextends Node\n",
			"addons/gf/kernel/core/private_helper.gd",
		)
		self.assertEqual(script.docs.description, [])
		self.assertEqual(script.docs.tags, {})
		self.assertEqual(script.api_owner_kind, "")
		self.assertEqual(script.api_owner_name, "")
		self.assertEqual(gf_api_owners.select_api_owners([script], ()), [])

	def test_private_visibility_does_not_relax_controlled_autoload_owner(self) -> None:
		source = '''## Private script note.
## @api private
## @api_owner autoload Gf
extends Node
## Public entry.
## @api public
func run() -> void:
	pass
'''
		contract = gf_api_owners.GF_AUTOLOAD_CONTRACT
		controlled = gdscript_api_parser.parse_gdscript_source(source, contract.source_path)
		with self.assertRaisesRegex(ValueError, "not public/protected"):
			gf_api_owners.select_api_owners([controlled], (contract,))
		unknown = gdscript_api_parser.parse_gdscript_source(source, "addons/gf/unknown_autoload.gd")
		with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
			gf_api_owners.select_api_owners([unknown], ())
		public_source = source.replace("@api private", "@api public", 1) + '''
## Keeps the implementation local to Gf.
## @api private
func _reset_cache() -> void:
	pass
'''
		public_owner = gdscript_api_parser.parse_gdscript_source(public_source, contract.source_path)
		self.assertEqual([member.name for member in public_owner.methods], ["run", "_reset_cache"])
		selected = gf_api_owners.select_api_owners([public_owner], (contract,))
		self.assertEqual([(owner.kind, owner.name) for owner in selected], [("autoload", "Gf")])
		self.assertEqual([member.name for member in selected[0].script.methods], ["run"])


class GeneratedTreeBoundaryTests(unittest.TestCase):
	def test_all_custom_cli_outputs_preserve_unowned_files_and_edits(self) -> None:
		with tempfile.TemporaryDirectory() as directory, contextlib.ExitStack() as patches:
			base = Path(directory)
			project = base / "project"
			source = project / "addons/gf/extensions/sample"
			source.mkdir(parents=True)
			(source / "sample.gd").write_text("## @api public\nclass_name GFSample\nextends RefCounted\n")
			packages = project / "packages"
			packages.mkdir()
			(packages / "sample.json").write_text(json.dumps({
				"schema_version": 1, "id": "gf.extension.sample", "kind": "extension",
				"gf_extension_id": "sample", "dependencies": [], "paths": ["addons/gf/extensions/sample/**"],
			}))
			for module in (generate_ai_api, generate_api_coverage_matrix, generate_api_reference, gf_api_owners.build_gf_package):
				patches.enter_context(mock.patch.object(module, "ROOT", project))
			patches.enter_context(mock.patch.object(gf_api_owners.build_gf_package, "PACKAGE_ROOT", packages))
			empty = base / "inputs"
			empty.mkdir()
			for name, module in (("ai", generate_ai_api), ("coverage", generate_api_coverage_matrix), ("reference", generate_api_reference)):
				with self.subTest(name=name), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
					out = base / name
					out.mkdir()
					args = ["--source", str(source), "--output", str(out), "--allow-unsafe-output-root"]
					catalog = base / "catalog"
					if name == "reference":
						args.extend(["--catalog", str(catalog)])
					if name == "coverage":
						args.extend(["--docs", str(empty), "--tests", str(empty)])
					canary = out / "notes.txt"
					canary.write_bytes(b"human")
					self.assertEqual(module.main(args), 2)
					self.assertEqual(canary.read_bytes(), b"human")
					self.assertFalse(catalog.exists())
					canary.unlink()
					self.assertEqual(module.main(args), 0)
					self.assertEqual(module.main([*args, "--check"]), 0)
					marker = out / generated_output_transaction.OWNERSHIP_FILE
					record = marker.read_bytes()
					catalog_before = {p: p.read_bytes() for p in catalog.rglob("*") if p.is_file()}
					canary.write_bytes(b"human")
					self.assertNotEqual(module.main([*args, "--check"]), 0)
					self.assertEqual(module.main(args), 2)
					self.assertEqual(marker.read_bytes(), record)
					self.assertEqual(canary.read_bytes(), b"human")
					canary.unlink()
					generated = next(path for path in out.rglob("*") if path.is_file() and path != marker)
					generated.write_bytes(b"edited")
					self.assertEqual(module.main(args), 2)
					self.assertEqual(generated.read_bytes(), b"edited")
					self.assertEqual({p: p.read_bytes() for p in catalog.rglob("*") if p.is_file()}, catalog_before)

	def test_custom_output_adopts_exact_legacy_tree_and_removes_stale_owned_files(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory) / "out"
			root.mkdir()
			(root / "old.md").write_bytes(b"old")
			generate_ai_api.write_outputs(root, {"old.md": "old"})
			generate_ai_api.write_outputs(root, {"sub/new.md": "new"})
			self.assertFalse((root / "old.md").exists())
			self.assertEqual((root / "sub/new.md").read_bytes(), b"new")
			with self.assertRaisesRegex(ValueError, "another generator"):
				generate_api_coverage_matrix.write_outputs(root, {"other": "new"})
			(root / "manual-directory").mkdir()
			with self.assertRaisesRegex(ValueError, "unowned or edited"):
				generate_ai_api.write_outputs(root, {"new.md": "next"})

	def test_custom_output_rechecks_moved_tree_before_publication(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory) / "out"
			generate_ai_api.write_outputs(root, {"old.md": "old"})
			replace = os.replace
			def concurrent_edit(src, dst):
				if src == root:
					(root / "late.txt").write_bytes(b"human")
				return replace(src, dst)
			with mock.patch.object(generated_output_transaction.os, "replace", side_effect=concurrent_edit):
				with self.assertRaisesRegex(ValueError, "unowned or edited"):
					generate_ai_api.write_outputs(root, {"new.md": "new"})
			self.assertEqual((root / "old.md").read_bytes(), b"old")
			self.assertEqual((root / "late.txt").read_bytes(), b"human")
			self.assertEqual(list(root.parent.iterdir()), [root])


	def test_failed_install_preserves_a_concurrently_created_destination(self) -> None:
		for had_previous_output in (False, True):
			with self.subTest(had_previous_output=had_previous_output):
				with tempfile.TemporaryDirectory() as temporary_directory:
					root = Path(temporary_directory) / "catalog"
					if had_previous_output:
						root.mkdir()
						(root / "old.bin").write_bytes(b"original")
					replace = generated_output_transaction.os.replace

					def create_concurrent_output(source: Path, target: Path) -> None:
						if ".staging-" in source.name and target == root:
							root.mkdir()
							(root / "concurrent.bin").write_bytes(b"another process")
							raise OSError("injected install collision")
						replace(source, target)

					with mock.patch.object(generated_output_transaction.os, "replace", side_effect=create_concurrent_output):
						with self.assertRaises((OSError, generated_output_transaction.GeneratedOutputTransactionError)) as raised:
							generated_output_transaction.replace_generated_trees([(root, {"new.bin": b"new"})])
					self.assertTrue((root / "concurrent.bin").exists(), "Rollback must not remove an installation it never owned")
					self.assertEqual((root / "concurrent.bin").read_bytes(), b"another process")
					if had_previous_output:
						self.assertIsInstance(raised.exception, generated_output_transaction.GeneratedOutputTransactionError)
						self.assertEqual(len(raised.exception.backup_paths), 1)
						self.assertEqual((raised.exception.backup_paths[0] / "old.bin").read_bytes(), b"original")
					else:
						self.assertIsInstance(raised.exception, OSError)

	def test_rollback_preserves_a_replacement_of_its_successfully_installed_tree(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parent = Path(temporary_directory)
			roots = [parent / "catalog", parent / "reference"]
			for root in roots:
				root.mkdir()
				(root / "old.bin").write_bytes(b"original")
			replace = generated_output_transaction.os.replace

			def replace_installed_output_before_later_failure(source: Path, target: Path) -> None:
				if ".staging-" in source.name and target == roots[1]:
					replace(roots[0], parent / "displaced-installation")
					roots[0].mkdir()
					(roots[0] / "concurrent.bin").write_bytes(b"another process")
					raise OSError("injected second install failure")
				replace(source, target)

			with mock.patch.object(generated_output_transaction.os, "replace", side_effect=replace_installed_output_before_later_failure):
				with self.assertRaises((OSError, generated_output_transaction.GeneratedOutputTransactionError)) as raised:
					generated_output_transaction.replace_generated_trees([(root, {"new.bin": b"new"}) for root in roots])
			self.assertTrue((roots[0] / "concurrent.bin").exists(), "Rollback must verify the installed directory identity")
			self.assertEqual((roots[0] / "concurrent.bin").read_bytes(), b"another process")
			self.assertEqual((roots[1] / "old.bin").read_bytes(), b"original")
			self.assertIsInstance(raised.exception, generated_output_transaction.GeneratedOutputTransactionError)
			self.assertEqual(len(raised.exception.backup_paths), 1)
			self.assertEqual((raised.exception.backup_paths[0] / "old.bin").read_bytes(), b"original")

	def test_successful_install_relinquishes_the_vacated_staging_path(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "catalog"
			replace = generated_output_transaction.os.replace
			reused_staging_paths: list[Path] = []

			def reuse_vacated_staging_path(source: Path, target: Path) -> None:
				replace(source, target)
				if ".staging-" in source.name and target == root:
					source.mkdir()
					(source / "concurrent.bin").write_bytes(b"another process")
					reused_staging_paths.append(source)

			with mock.patch.object(generated_output_transaction.os, "replace", side_effect=reuse_vacated_staging_path):
				generated_output_transaction.replace_generated_trees([(root, {"new.bin": b"new"})])
			self.assertEqual((root / "new.bin").read_bytes(), b"new")
			self.assertEqual(len(reused_staging_paths), 1)
			self.assertTrue((reused_staging_paths[0] / "concurrent.bin").exists(), "Final cleanup must not revisit a successfully moved staging path")
			self.assertEqual((reused_staging_paths[0] / "concurrent.bin").read_bytes(), b"another process")

	def test_interrupt_during_any_tree_install_restores_all_old_bytes(self) -> None:
		for interrupted_root in (0, 1):
			for interruption in (KeyboardInterrupt, SystemExit):
				with self.subTest(root=interrupted_root, interruption=interruption):
					with tempfile.TemporaryDirectory() as temporary_directory:
						parent = Path(temporary_directory)
						roots = [parent / "catalog", parent / "reference"]
						for root in roots:
							root.mkdir()
							(root / "old.bin").write_bytes(b"old\x00bytes")
						replace = generated_output_transaction.os.replace

						def interrupt_install(source: Path, target: Path) -> None:
							if ".staging-" in source.name and target == roots[interrupted_root]:
								raise interruption("injected install interruption")
							replace(source, target)

						with mock.patch.object(generated_output_transaction.os, "replace", side_effect=interrupt_install):
							with self.assertRaises(interruption):
								generated_output_transaction.replace_generated_trees([
									(root, {"new.bin": b"new bytes"}) for root in roots
								])
						for root in roots:
							self.assertEqual((root / "old.bin").read_bytes(), b"old\x00bytes")
							self.assertFalse((root / "new.bin").exists())

	def test_second_interrupt_during_rollback_retains_original_backup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "catalog"
			root.mkdir()
			(root / "old.bin").write_bytes(b"original")
			replace = generated_output_transaction.os.replace

			def interrupt_install_and_restore(source: Path, target: Path) -> None:
				if ".staging-" in source.name or source.name == "previous":
					raise KeyboardInterrupt("injected interruption")
				replace(source, target)

			with mock.patch.object(generated_output_transaction.os, "replace", side_effect=interrupt_install_and_restore):
				try:
					generated_output_transaction.replace_generated_trees([(root, {"new.bin": b"new"})])
				except BaseException as error:
					self.assertIsInstance(error, generated_output_transaction.GeneratedOutputTransactionError)
					self.assertIsInstance(error.original_error, KeyboardInterrupt)
					self.assertEqual(len(error.backup_paths), 1)
					self.assertEqual((error.backup_paths[0] / "old.bin").read_bytes(), b"original")
				else:
					self.fail("Interrupted replacement must report its retained recovery data")

	def test_nonportable_or_escaping_keys_are_rejected_before_root_creation(self) -> None:
		invalid_keys = (
			"C:drive-relative.txt",
			"/rooted.txt",
			"\\rooted.txt",
			"folder\\child.txt",
			"folder//child.txt",
			"CON.txt",
			"trailing./child.txt",
			"control\x01.txt",
		)
		with tempfile.TemporaryDirectory() as temporary_directory:
			parent = Path(temporary_directory)
			for index, key in enumerate(invalid_keys):
				root = parent / f"output-{index}"
				with self.subTest(key=key):
					with self.assertRaises(ValueError):
						generated_output_transaction.replace_generated_trees(
							[(root, {key: "payload"})]
						)
					self.assertFalse(root.exists())

	def test_casefold_and_unicode_normalization_collisions_are_rejected(self) -> None:
		collisions = (
			{"Folder/API.md": "a", "folder/api.MD": "b"},
			{"café.md": "a", "cafe\u0301.md": "b"},
			{"Folder/first.md": "a", "folder/second.md": "b"},
			{"café/first.md": "a", "cafe\u0301/second.md": "b"},
		)
		with tempfile.TemporaryDirectory() as temporary_directory:
			parent = Path(temporary_directory)
			for index, files in enumerate(collisions):
				root = parent / f"collision-{index}"
				with self.subTest(files=files):
					with self.assertRaisesRegex(ValueError, "portable path collision"):
						generated_output_transaction.replace_generated_trees([(root, files)])
					self.assertFalse(root.exists())

	def test_shared_tree_comparator_reports_missing_stale_and_extra(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "stale.txt").write_text("old", encoding="utf-8")
			(root / "extra.txt").write_text("extra", encoding="utf-8")
			mismatches = generated_output_transaction.compare_generated_tree(
				root,
				{"stale.txt": "new", "missing.txt": "new"},
			)
			self.assertEqual(
				mismatches,
				["missing: missing.txt", "stale: stale.txt", "extra: extra.txt"],
			)

	def test_transaction_preserves_binary_payload_bytes(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "binary-output"
			payload = b"\x00GF\xff\r\n"
			generated_output_transaction.replace_generated_trees(
				[(root, {"empty": None, "nested/payload.bin": payload})]
			)
			self.assertEqual((root / "nested/payload.bin").read_bytes(), payload)
			self.assertTrue((root / "empty").is_dir())

	def test_file_cannot_be_a_portable_ancestor_of_another_entry(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "ancestor-conflict"
			with self.assertRaisesRegex(ValueError, "ancestor directory"):
				generated_output_transaction.replace_generated_trees(
					[(root, {"Folder": b"file", "Folder/child.txt": b"child"})]
				)
			self.assertFalse(root.exists())


NESTED_PUBLIC_API_SOURCE = '''## Public owner.
## @api public
class_name GFNested
extends RefCounted

## Public nested handle.
## @api public
class Handle extends RefCounted:
	## Advance the handle.
	## @api public
	func tick() -> void:
		pass
	## Nested public detail.
	## @api public
	class Detail:
		## Read detail.
		## @api protected
		func inspect() -> int:
			return 1
		## Private detail state.
		## @api private
		var secret_state: int = 0

## Private nested handle.
## @api private
class Secret:
	## Hidden by the private parent.
	## @api public
	class Hidden:
		pass
'''


class ApiParseSnapshotTests(unittest.TestCase):
	def setUp(self) -> None:
		temporary_directory = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_directory.cleanup)
		self.root = Path(temporary_directory.name)
		self.source_root = self.root / "addons/gf/extensions/cache"
		self.path = self.write_source("addons/gf/extensions/cache/nested.gd", NESTED_PUBLIC_API_SOURCE)
		self.manifest = {
			"schema_version": 1,
			"id": "gf.extension.cache",
			"kind": "extension",
			"gf_extension_id": "cache",
			"dependencies": [],
			"paths": ["addons/gf/extensions/cache/**"],
		}
		self.manifest_path = self.write_source("packages/cache.json", json.dumps(self.manifest))
		for module, name, value in (
			(gf_api_owners.build_gf_package, "ROOT", self.root),
			(gf_api_owners.build_gf_package, "PACKAGE_ROOT", self.root / "packages"),
			(generate_api_reference, "ROOT", self.root),
			(generate_ai_api, "ROOT", self.root),
		):
			patcher = mock.patch.object(module, name, value)
			patcher.start()
			self.addCleanup(patcher.stop)

	def write_source(self, relative: str, source: str) -> Path:
		path = self.root / relative
		path.parent.mkdir(parents=True, exist_ok=True)
		path.write_bytes(source.encode("utf-8"))
		return path

	def parse(self) -> gdscript_api_parser.ApiScript:
		return gdscript_api_parser.parse_gdscript_file(self.path, self.source_root, self.root)

	def render(self, script: gdscript_api_parser.ApiScript) -> tuple[dict, dict, dict]:
		owners = [
			gf_api_owners.ApiOwner(owner.kind, owner.name, owner.script, "gf.extension.cache")
			for owner in gf_api_owners.select_api_owners([script], ())
		]
		classes = generate_api_reference.api_classes_from_owners(owners)
		catalog = generate_api_reference.render_catalog_files(classes, self.source_root)
		return (
			catalog,
			generate_api_reference.render_reference_files(classes, catalog["index.xml"]),
			generate_ai_api.render_outputs(owners, self.source_root),
		)

	def test_identical_source_is_bound_to_root_source_root_and_path(self) -> None:
		other_root = self.root / "other"
		other_path = other_root / self.path.relative_to(self.root)
		other_path.parent.mkdir(parents=True)
		other_path.write_bytes(self.path.read_bytes())
		other_source_root = other_root / self.source_root.relative_to(self.root)
		snapshot = WorkspaceSnapshot(self.root)
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			gdscript_api_parser.api_parse_snapshot(snapshot),
		):
			first = self.parse()
			other = gdscript_api_parser.parse_gdscript_file(other_path, other_source_root, other_root)
			self.assertEqual(first, other)
			self.assertEqual(self.parse(), first)
			self.assertEqual(parse.call_count, 2)
			broader = gdscript_api_parser.parse_gdscript_file(self.path, self.root / "addons/gf", self.root)
			self.assertEqual(broader.module, "extensions/cache")
			self.assertNotEqual(broader.module, first.module)
			different_root = gdscript_api_parser.parse_gdscript_file(self.path, self.source_root, self.root / "addons")
			self.assertEqual(different_root.path, "gf/extensions/cache/nested.gd")
			renamed = self.write_source("addons/gf/extensions/cache/renamed.gd", NESTED_PUBLIC_API_SOURCE)
			self.assertEqual(gdscript_api_parser.parse_gdscript_file(renamed, self.source_root, self.root).path, "addons/gf/extensions/cache/renamed.gd")
			self.assertEqual(parse.call_count, 5)

	def test_same_size_and_mtime_changes_and_missing_files_are_read_live(self) -> None:
		original_stat = self.path.stat()
		changed = NESTED_PUBLIC_API_SOURCE.replace("Public owner.", "Public other.")
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)),
		):
			first = self.parse()
			self.path.write_bytes(changed.encode("utf-8"))
			os.utime(self.path, ns=(original_stat.st_atime_ns, original_stat.st_mtime_ns))
			self.assertEqual(self.path.stat().st_size, original_stat.st_size)
			self.assertEqual(self.path.stat().st_mtime_ns, original_stat.st_mtime_ns)
			second = self.parse()
			self.assertEqual(second.docs.description, ["Public other."])
			self.assertNotEqual(first, second)
			self.path.unlink()
			with self.assertRaises(FileNotFoundError):
				self.parse()
			self.path.write_bytes(changed.encode("utf-8"))
			self.assertEqual(self.parse(), second)
			self.assertEqual(parse.call_count, 2)

	def test_miss_and_hit_results_isolate_nested_consumer_mutations(self) -> None:
		expected = self.parse()
		expected_outputs = self.render(expected)
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)),
		):
			first = self.parse()
			first.docs.description.append("Consumer note")
			first.docs.tags["api"][0] = "private"
			first.inner_classes[0].methods[0].decorators.append("@rpc")
			first.inner_classes[0].inner_classes[0].methods[0].signature = "func changed() -> void:"
			first.inner_classes.pop()
			second = self.parse()
			self.assertEqual(second, expected)
			self.assertEqual(self.render(second), expected_outputs)
			second.inner_classes[0].inner_classes[0].methods[0].docs.tags["api"].clear()
			third = self.parse()
			self.assertEqual(third, expected)
			self.assertEqual(self.render(third), expected_outputs)
			self.assertEqual(parse.call_count, 1)

	def test_parse_failures_are_retried_and_read_failures_cannot_reuse_success(self) -> None:
		invalid = "## @api_owner 9invalid Gf\nextends Node\n"
		self.path.write_bytes(invalid.encode("utf-8"))
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)),
		):
			for _attempt in range(2):
				with self.assertRaisesRegex(ValueError, "@api_owner kind is invalid"):
					self.parse()
			self.assertEqual(parse.call_count, 2)
			self.path.write_bytes(NESTED_PUBLIC_API_SOURCE.encode("utf-8"))
			expected = self.parse()
			self.assertEqual(self.parse(), expected)
			self.path.write_bytes(b"\xff")
			with self.assertRaises(UnicodeDecodeError):
				self.parse()
			self.path.write_bytes(invalid.encode("utf-8"))
			with self.assertRaisesRegex(ValueError, "@api_owner kind is invalid"):
				self.parse()
			self.assertEqual(parse.call_count, 4)

	def test_nested_scopes_restore_after_exception_and_new_invocations_are_cold(self) -> None:
		outer = WorkspaceSnapshot(self.root)
		with mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse:
			with gdscript_api_parser.api_parse_snapshot(outer):
				self.parse()
				self.parse()
				with self.assertRaisesRegex(RuntimeError, "inner failure"):
					with gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)):
						self.parse()
						self.parse()
						raise RuntimeError("inner failure")
				self.parse()
				self.assertEqual(parse.call_count, 2)
				with gdscript_api_parser.api_parse_snapshot(None):
					self.parse()
					self.parse()
				self.parse()
				self.assertEqual(parse.call_count, 4)
			self.parse()
			self.parse()
			self.assertEqual(parse.call_count, 6)
			with gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)):
				self.parse()
				self.parse()
			self.assertEqual(parse.call_count, 7)
			with self.assertRaisesRegex(RuntimeError, "outer failure"):
				with gdscript_api_parser.api_parse_snapshot(outer):
					self.parse()
					raise RuntimeError("outer failure")
			self.parse()
			self.assertEqual(parse.call_count, 8)

	def test_owner_inventory_and_private_inheritance_are_rechecked(self) -> None:
		with gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)):
			self.assertEqual([owner.name for owner in gf_api_owners.collect_api_owners(self.source_root, self.root)], ["GFNested"])
			added = self.write_source("addons/gf/extensions/cache/added.gd", NESTED_PUBLIC_API_SOURCE.replace("GFNested", "GFAdded"))
			self.assertEqual({owner.name for owner in gf_api_owners.collect_api_owners(self.source_root, self.root)}, {"GFNested", "GFAdded"})
			renamed = self.source_root / "moved.gd"
			added.rename(renamed)
			owners = gf_api_owners.collect_api_owners(self.source_root, self.root)
			self.assertEqual(next(owner.script.path for owner in owners if owner.name == "GFAdded"), "addons/gf/extensions/cache/moved.gd")
			renamed.unlink()
			self.assertEqual([owner.name for owner in gf_api_owners.collect_api_owners(self.source_root, self.root)], ["GFNested"])
			base_source = ClasslessProtectedOverrideOwnerTests.BASE.replace("@api public", "@api framework_internal", 1)
			base = self.write_source("addons/gf/extensions/cache/base.gd", base_source)
			self.write_source("addons/gf/extensions/cache/child.gd", ClasslessProtectedOverrideOwnerTests.CHILD)
			self.assertEqual([owner.name for owner in gf_api_owners.collect_api_owners(self.source_root, self.root)], ["GFNested"])
			base.write_bytes(base_source.replace("func _read(", "func _other(").encode("utf-8"))
			with self.assertRaisesRegex(ValueError, "classless public API script has no controlled owner"):
				gf_api_owners.collect_api_owners(self.source_root, self.root)

	def test_package_changes_are_checked_even_when_parses_are_cached(self) -> None:
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)),
		):
			self.assertEqual(gf_api_owners.collect_api_owners(self.source_root, self.root)[0].package_id, "gf.extension.cache")
			for change, error in (
				({"dependencies": ["gf.missing"]}, "dependency module is not declared"),
				({"exclude_paths": ["addons/gf/extensions/cache/nested.gd"]}, "exactly one package"),
			):
				with self.subTest(change=change):
					self.manifest_path.write_bytes(json.dumps({**self.manifest, **change}).encode("utf-8"))
					with self.assertRaisesRegex(ValueError, error):
						gf_api_owners.collect_api_owners(self.source_root, self.root)
			self.manifest_path.write_bytes(json.dumps({**self.manifest, "id": "gf.extension.changed"}).encode("utf-8"))
			self.assertEqual(gf_api_owners.collect_api_owners(self.source_root, self.root)[0].package_id, "gf.extension.changed")
			self.assertEqual(parse.call_count, 1)

	def test_ai_index_uses_one_filesystem_inventory_for_packages_and_classes(self) -> None:
		package = gf_api_owners.build_gf_package
		with (
			mock.patch.object(build_gf_ai_developer_kit, "ROOT", self.root),
			mock.patch.object(build_gf_ai_developer_kit, "API_INDEX_PATH", self.root / "addons/gf/api_index.json"),
			mock.patch.object(build_gf_ai_developer_kit, "read_plugin_version", return_value="1.0.0"),
			mock.patch.object(gf_api_owners, "CONTROLLED_AUTOLOAD_CONTRACTS", ()),
			mock.patch.object(package, "collect_package_files", wraps=package.collect_package_files) as expand,
		):
			index = build_gf_ai_developer_kit.render_api_index()
		expand.assert_called_once()
		self.assertEqual(index["classes"]["GFNested"]["package_id"], "gf.extension.cache")
		self.assertEqual(index["packages"][0]["representative_path"], index["classes"]["GFNested"]["path"])

	def test_autoload_support_outside_source_root_remains_live(self) -> None:
		contract = gf_api_owners.GF_AUTOLOAD_CONTRACT
		self.write_source(contract.source_path, "## @api public\n## @api_owner autoload Gf\nextends Node\n## @api public\nfunc ping() -> void:\n\tpass\n")
		registration_source = 'const AUTOLOAD_NAME: String = "Gf"\nconst AUTOLOAD_PATH: String = "res://addons/gf/kernel/core/gf.gd"\nfunc register(plugin):\n\tplugin.add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)\n'
		registration = self.write_source(contract.registration_script_path, registration_source)
		resolver_source = 'const AUTOLOAD_NAME: StringName = &"Gf"\n'
		resolver = self.write_source(contract.runtime_resolver_script_path, resolver_source)
		self.write_source("packages/kernel.json", json.dumps({
			"schema_version": 1, "id": "gf.kernel", "kind": "kernel", "dependencies": [], "paths": ["addons/gf/kernel/**"],
		}))
		source_root = self.root / "addons/gf/kernel/core"
		with gdscript_api_parser.api_parse_snapshot(WorkspaceSnapshot(self.root)):
			self.assertEqual([owner.name for owner in gf_api_owners.collect_api_owners(source_root, self.root)], ["Gf"])
			registration.write_bytes(registration_source.replace('"Gf"', '"Gx"').encode("utf-8"))
			with self.assertRaisesRegex(ValueError, "plugin autoload name"):
				gf_api_owners.collect_api_owners(source_root, self.root)
			registration.write_bytes(registration_source.replace("plugin.add_autoload_singleton", "# plugin.add_autoload_singleton").encode("utf-8"))
			with self.assertRaisesRegex(ValueError, "registration must use"):
				gf_api_owners.collect_api_owners(source_root, self.root)
			registration.write_bytes(registration_source.encode("utf-8"))
			resolver.write_bytes(resolver_source.replace('"Gf"', '"Gx"').encode("utf-8"))
			with self.assertRaisesRegex(ValueError, "runtime autoload resolver name"):
				gf_api_owners.collect_api_owners(source_root, self.root)
			resolver.write_bytes(resolver_source.encode("utf-8"))
			self.assertEqual([owner.name for owner in gf_api_owners.collect_api_owners(source_root, self.root)], ["Gf"])

	def test_registry_adapter_order_reuses_only_parses_and_keeps_other_adapters_cold(self) -> None:
		calls: list[str] = []

		def consume(name: str, *, allow_breaking_api: bool = False) -> dict:
			calls.append(name)
			owners = generate_ai_api.collect_api(self.source_root) if name == "ai_api" else generate_api_reference.collect_api_owner_model(self.source_root)
			return {"ok": True, "consumer": name, "owners": owners, "allow_breaking_api": allow_breaking_api}

		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			mock.patch.object(gf_maintenance.gf_maintenance_static_checks, "api_reference_check", side_effect=lambda: consume("api")),
			mock.patch.object(gf_maintenance.gf_maintenance_static_checks, "ai_api_check", side_effect=lambda: consume("ai_api")),
			mock.patch.object(gf_maintenance.gf_maintenance_static_checks, "docs_quality_check", side_effect=lambda: consume("docs")),
			mock.patch.object(gf_maintenance, "changelog_policy", side_effect=lambda **kwargs: consume("changelog_policy", **kwargs)),
		):
			registry = gf_maintenance.maintenance_in_process_adapter_registry(allow_breaking_api=True)
			for order in (("api", "ai_api", "changelog_policy"), ("changelog_policy", "ai_api", "api")):
				before = parse.call_count
				with mock.patch.object(gf_maintenance, "_ACTIVE_WORKSPACE_SNAPSHOT", WorkspaceSnapshot(self.root)):
					results = [registry[name]() for name in order]
					self.assertEqual([result["consumer"] for result in results], list(order))
					self.assertTrue(next(result for result in results if result["consumer"] == "changelog_policy")["allow_breaking_api"])
					self.assertTrue(all(result["owners"] == results[0]["owners"] for result in results))
					self.assertEqual(parse.call_count, before + 1)
					registry["docs"]()
					self.assertEqual(parse.call_count, before + 2)
			self.assertEqual(calls, ["api", "ai_api", "changelog_policy", "docs", "changelog_policy", "ai_api", "api", "docs"])

	def test_standalone_generator_calls_do_not_activate_maintenance_snapshot(self) -> None:
		snapshot = WorkspaceSnapshot(self.root)
		with (
			mock.patch.object(gdscript_api_parser, "parse_gdscript_source", wraps=gdscript_api_parser.parse_gdscript_source) as parse,
			mock.patch.object(gf_maintenance, "_ACTIVE_WORKSPACE_SNAPSHOT", snapshot),
			mock.patch.object(generate_ai_api, "DEFAULT_OUTPUT_ROOT", self.root / "ai_analysis/generated_api"),
			mock.patch.object(generate_ai_api, "check_outputs", return_value=0) as check,
		):
			with gdscript_api_parser.api_parse_snapshot(snapshot):
				self.parse()
			for _invocation in range(2):
				self.assertEqual(generate_ai_api.main(["--source", "addons/gf/extensions/cache", "--check"]), 0)
			self.assertEqual(parse.call_count, 3)
			self.assertEqual(check.call_count, 2)
			self.assertEqual(check.call_args_list[0], check.call_args_list[1])


class NestedPublicApiConsumerTests(unittest.TestCase):
	def setUp(self) -> None:
		script = gdscript_api_parser.parse_gdscript_source(
			NESTED_PUBLIC_API_SOURCE, "addons/gf/nested.gd", "kernel",
		)
		self.owners = gf_api_owners.select_api_owners([script], ())
		self.classes = generate_api_reference.api_classes_from_owners(self.owners)
		self.catalog = generate_api_reference.render_catalog_files(self.classes, ROOT / "addons/gf")
		self.reference = generate_api_reference.render_reference_files(self.classes, self.catalog["index.xml"])
		self.detail = self.classes[0].inner_classes[0].inner_classes[0]

	def test_quoted_inheritance_flows_to_catalog_reference_and_ai_digests(self) -> None:
		source = NESTED_PUBLIC_API_SOURCE.replace("extends RefCounted", 'extends "res://owner.gd"', 1)
		source = source.replace("class Handle extends RefCounted:", 'class Handle extends "res://handle.gd":')
		source = source.replace("class Detail:", "class Detail extends 'res://detail.gd'.Handle:")

		def render(text: str) -> tuple[dict[str, str], dict[str, str], dict[str, object]]:
			script = gdscript_api_parser.parse_gdscript_source(text, "addons/gf/nested.gd", "kernel")
			owners = [
				gf_api_owners.ApiOwner(owner.kind, owner.name, owner.script, "gf.kernel")
				for owner in gf_api_owners.select_api_owners([script], ())
			]
			classes = generate_api_reference.api_classes_from_owners(owners)
			catalog = generate_api_reference.render_catalog_files(classes, ROOT / "addons/gf")
			reference = generate_api_reference.render_reference_files(classes, catalog["index.xml"])
			ai = json.loads(generate_ai_api.render_outputs(owners, ROOT / "addons/gf")["api.json"])
			return catalog, reference, ai

		catalog, reference, ai = render(source)
		root = ET.fromstring(catalog["classes/GFNested.xml"])
		self.assertEqual(root.get("extends"), '"res://owner.gd"')
		self.assertEqual(root.find("innerClasses/class").get("extends"), '"res://handle.gd"')
		self.assertEqual(root.find("innerClasses/class/innerClasses/class").get("extends"), "'res://detail.gd'.Handle")
		for inheritance in ('"res://owner.gd"', '"res://handle.gd"', "'res://detail.gd'.Handle"):
			self.assertIn(f"继承：`{inheritance}`", reference["classes/GFNested.md"])
		self.assertEqual(ai["files"][0]["extends"], '"res://owner.gd"')
		self.assertEqual(ai["files"][0]["inner_classes"][0]["extends"], '"res://handle.gd"')
		self.assertEqual(ai["files"][0]["inner_classes"][0]["inner_classes"][0]["extends"], "'res://detail.gd'.Handle")
		for path in ("owner.gd", "handle.gd", "detail.gd"):
			with self.subTest(changed_base=path):
				changed_catalog, _reference, changed_ai = render(source.replace(path, "other_" + path))
				self.assertNotEqual(ET.fromstring(catalog["index.xml"]).get("sourceDigest"), ET.fromstring(changed_catalog["index.xml"]).get("sourceDigest"))
				self.assertNotEqual(ai["source_digest"], changed_ai["source_digest"])

	def test_nested_catalog_contains_the_recursive_public_tree(self) -> None:
		root = ET.fromstring(self.catalog["classes/GFNested.xml"])
		detail = root.find("innerClasses/class/innerClasses/class")
		self.assertIsNotNone(detail)
		self.assertEqual(detail.get("fullName"), "GFNested.Handle.Detail")
		self.assertEqual(detail.find("methods/member").get("name"), "inspect")
		self.assertNotIn("Secret", self.catalog["classes/GFNested.xml"])
		self.assertNotIn("Hidden", self.catalog["classes/GFNested.xml"])
		self.assertNotIn("secret_state", self.catalog["classes/GFNested.xml"])

	def test_nested_reference_has_owner_qualified_sections_and_anchors(self) -> None:
		page = self.reference["classes/GFNested.md"]
		self.assertIn("### GFNested.Handle.Detail\n", page)
		self.assertIn("func inspect() -> int:", page)
		self.assertIn('<a id="member-gfnested-handle-detail-methods-inspect"></a>', page)
		self.assertNotIn("Secret", page)
		self.assertNotIn("Hidden", page)
		self.assertNotIn("secret_state", page)
		self.assertEqual(generate_api_reference.validate_generated_reference_links(self.reference), [])

	def test_nested_index_locator_and_coverage_matrix_share_the_top_level_page(self) -> None:
		index = ET.fromstring(self.catalog["index.xml"])
		refs = index.findall("module/class")
		self.assertEqual({ref.get("name") for ref in refs}, {
			"GFNested", "GFNested.Handle", "GFNested.Handle.Detail",
		})
		self.assertEqual({ref.get("path") for ref in refs}, {"classes/GFNested.xml"})
		snapshot = gf_maintenance.parse_api_catalog_snapshot(
			self.catalog["index.xml"], self.catalog.get, "nested fixture",
		)
		self.assertEqual(snapshot["errors"], [])
		self.assertEqual(set(snapshot["classes"]), {ref.get("name") for ref in refs})
		self.assertIn("method:inspect", snapshot["classes"]["GFNested.Handle.Detail"]["members"])
		entry = generate_api_coverage_matrix.build_class_entry(self.detail, [], [], [])
		self.assertEqual(entry["top_level"], "GFNested")
		self.assertEqual(entry["reference_page"], "docs/zh/reference/api/classes/GFNested.md")
		self.assertEqual(
			generate_api_reference.class_reference_link(self.detail),
			"classes/GFNested.md#gfnestedhandledetail",
		)

	def test_coverage_rejects_missing_second_level_member_anchor(self) -> None:
		with contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(generate_api_reference.check_reference_coverage(self.classes, self.reference), 0)
		anchor = generate_api_reference.member_anchor_id(self.detail, "methods", self.detail.methods[0])
		# 同时移除锚点和摘要链接，确保覆盖检查会核对嵌套声明，普通链接检查无法识别该遗漏。
		self.reference["classes/GFNested.md"] = "\n".join(
			line for line in self.reference["classes/GFNested.md"].splitlines()
			if anchor not in line
		) + "\n"
		with contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(generate_api_reference.check_reference_coverage(self.classes, self.reference), 1)


class PublicAiApiTests(unittest.TestCase):
	def test_public_inner_classes_bind_ai_projection_and_both_digests(self) -> None:
		source = NESTED_PUBLIC_API_SOURCE
		def render(text: str) -> dict[str, str]:
			script = gdscript_api_parser.parse_gdscript_source(text, "addons/gf/nested.gd", "kernel")
			owners = [
				gf_api_owners.ApiOwner(owner.kind, owner.name, owner.script, "gf.kernel")
				for owner in gf_api_owners.select_api_owners([script], ())
			]
			return generate_ai_api.render_outputs(owners, ROOT / "addons/gf")

		outputs = render(source)
		first = json.loads(outputs["api.json"])
		moved = json.loads(render(source.replace("class Handle", "\nclass Handle"))["api.json"])
		changed = json.loads(render(source.replace("tick()", "tick(delta: float)"))["api.json"])
		deep_changed = json.loads(render(source.replace("inspect()", "inspect(depth: int)"))["api.json"])
		documented = json.loads(render(source.replace("Advance the handle.", "Advance one step."))["api.json"])
		inner = first["files"][0]["inner_classes"][0]
		self.assertEqual(inner["owner_name"], "GFNested.Handle")
		self.assertEqual(inner["methods"][0]["name"], "tick")
		self.assertEqual(inner["inner_classes"][0]["owner_name"], "GFNested.Handle.Detail")
		self.assertEqual(first["inner_class_count"], 2)
		self.assertEqual(first["public_method_count"], 2)
		self.assertNotIn("Secret", outputs["api.json"])
		self.assertNotIn("Hidden", outputs["api.json"])
		self.assertNotIn("secret_state", outputs["api.json"])
		self.assertIn("GFNested.Handle.Detail", outputs["modules/kernel.md"])
		self.assertIn("func tick()", outputs["modules/kernel.md"])
		self.assertEqual(first["source_digest"], moved["source_digest"])
		self.assertNotEqual(first["location_digest"], moved["location_digest"])
		self.assertNotEqual(first["source_digest"], changed["source_digest"])
		self.assertNotEqual(first["source_digest"], deep_changed["source_digest"])
		self.assertNotEqual(first["source_digest"], documented["source_digest"])

	def test_cli_reports_owner_drift_without_a_traceback(self) -> None:
		stderr = io.StringIO()
		with mock.patch.object(
			generate_ai_api,
			"collect_api",
			side_effect=ValueError("owner drift"),
		), contextlib.redirect_stderr(stderr):
			status = generate_ai_api.main(["--check"])
		self.assertEqual(status, 2)
		self.assertIn("AI API generation input is invalid: owner drift", stderr.getvalue())

	def test_public_profile_excludes_internal_classes_and_members_without_mutating_input(self) -> None:
		public_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="run",
			signature="func run() -> void:",
			line=10,
			docs=api_docs("public"),
		)
		internal_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="debug_only",
			signature="func debug_only() -> void:",
			line=20,
			docs=api_docs("framework_internal"),
		)
		protected_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="inspect",
			signature="func inspect() -> void:",
			line=15,
			docs=api_docs("protected"),
		)
		layer_internal_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="bridge_only",
			signature="func bridge_only() -> void:",
			line=16,
			docs=api_docs("layer_internal"),
		)
		private_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="implementation_detail",
			signature="func implementation_detail() -> void:",
			line=17,
			docs=api_docs(""),
		)
		public_script = gdscript_api_parser.ApiScript(
			path="addons/gf/public.gd",
			module="kernel",
			class_name="GFPublic",
			docs=api_docs("public"),
			methods=[
				public_method,
				protected_method,
				internal_method,
				layer_internal_method,
				private_method,
			],
		)
		internal_script = gdscript_api_parser.ApiScript(
			path="addons/gf/internal.gd",
			module="kernel",
			class_name="GFInternal",
			docs=api_docs("framework_internal"),
			methods=[internal_method],
		)
		classless_public = gdscript_api_parser.ApiScript(
			path="addons/gf/gf.gd",
			module="kernel",
			api_owner_kind="autoload",
			api_owner_name="Gf",
			docs=api_docs("public"),
			methods=[public_method, internal_method],
		)

		class_owners = gf_api_owners.select_api_owners(
			[public_script, internal_script],
			(),
		)
		autoload_contract = gf_api_owners.ApiAutoloadContract(
			name="Gf",
			source_path="addons/gf/gf.gd",
			resource_path="res://addons/gf/gf.gd",
			package_id="gf.kernel",
			registration_script_path="registration.gd",
			runtime_resolver_script_path="resolver.gd",
		)
		classless_public.extends = "Node"
		autoload_owners = gf_api_owners.select_api_owners(
			[classless_public],
			(autoload_contract,),
		)
		filtered = [*class_owners, *autoload_owners]

		self.assertEqual([(owner.kind, owner.name) for owner in filtered], [
			("class", "GFPublic"),
			("autoload", "Gf"),
		])
		self.assertEqual(
			[[method.name for method in owner.script.methods] for owner in filtered],
			[["run", "inspect"], ["run"]],
		)
		self.assertEqual(len(public_script.methods), 5)
		self.assertEqual(len(classless_public.methods), 2)
		with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
			gf_api_owners.select_api_owners([
				gdscript_api_parser.ApiScript(
					path="addons/gf/unknown.gd",
					module="kernel",
					methods=[public_method],
				)
			], ())

	def test_semantic_digest_ignores_source_lines_but_location_digest_tracks_them(self) -> None:
		def make_owner(line: int, signature: str = "func run() -> void:") -> gf_api_owners.ApiOwner:
			script = gdscript_api_parser.ApiScript(
				path="addons/gf/public.gd",
				module="kernel",
				class_name="GFPublic",
				line=line,
				docs=api_docs("public", "Public class."),
				methods=[gdscript_api_parser.ApiMember(
					kind="method",
					name="run",
					signature=signature,
					line=line + 4,
					docs=api_docs("public"),
				)],
			)
			return gf_api_owners.ApiOwner("class", "GFPublic", script, "gf.kernel")

		first = json.loads(generate_ai_api.render_outputs([make_owner(3)], ROOT / "addons/gf")["api.json"])
		second = json.loads(generate_ai_api.render_outputs([make_owner(30)], ROOT / "addons/gf")["api.json"])
		changed = json.loads(generate_ai_api.render_outputs([
			make_owner(30, "func run(value: int) -> void:")
		], ROOT / "addons/gf")["api.json"])
		self.assertEqual(first["schema_version"], 4)
		self.assertEqual(first["owner_count"], 1)
		self.assertEqual(first["files"][0]["owner_kind"], "class")
		self.assertEqual(first["files"][0]["owner_name"], "GFPublic")
		self.assertEqual(first["files"][0]["package_id"], "gf.kernel")
		with self.assertRaisesRegex(ValueError, "class owner identity"):
			generate_ai_api.render_outputs([
				gf_api_owners.ApiOwner("class", "Alias", make_owner(3).script, "gf.kernel")
			], ROOT / "addons/gf")
		mismatched_autoload_script = make_owner(3).script
		mismatched_autoload_script.class_name = ""
		mismatched_autoload_script.api_owner_kind = "autoload"
		mismatched_autoload_script.api_owner_name = "Other"
		with self.assertRaisesRegex(ValueError, "autoload owner identity"):
			generate_ai_api.render_outputs([
				gf_api_owners.ApiOwner(
					"autoload",
					"Gf",
					mismatched_autoload_script,
					"gf.kernel",
				)
			], ROOT / "addons/gf")
		self.assertEqual(first["source_digest"], second["source_digest"])
		self.assertNotEqual(first["location_digest"], second["location_digest"])
		self.assertNotEqual(second["source_digest"], changed["source_digest"])


class MarkdownStructureTests(unittest.TestCase):
	def test_visible_headings_ignore_comments_and_exact_fence_rules(self) -> None:
		text = '''# Visible
<!--
## Commented
-->
~~~~gdscript
## Fenced
~~~
## Still Fenced
~~~~
## Visible Section
'''
		headings = check_docs_quality.visible_markdown_headings(text)
		self.assertEqual(headings, [(1, 1, "Visible"), (10, 2, "Visible Section")])

	def test_explicit_heading_ids_match_mkdocs_attr_list_anchors(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			path = Path(temporary_directory) / "page.md"
			path.write_text(
				"# 页面\n\n## 中文标题 { #stable-task-anchor }\n",
				encoding="utf-8",
			)
			self.assertEqual(
				check_docs_quality.collect_markdown_heading_anchors(path),
				{"页面", "stable-task-anchor"},
			)

	def test_file_shape_supports_tilde_and_long_fences(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "docs"
			root.mkdir()
			path = root / "page.md"
			path.write_text(
				"# Page\n\n~~~~text\n# Not an H1\n~~~\n# Still not an H1\n~~~~\n",
				encoding="utf-8",
			)
			self.assertEqual(
				check_docs_quality.check_file(path, root, 50, 50, 500),
				[],
			)

	def test_hidden_or_fenced_headings_cannot_satisfy_entry_templates(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "docs"
			kernel = root / "kernel"
			standard = root / "standard"
			kernel.mkdir(parents=True)
			standard.mkdir(parents=True)
			(kernel / "child.md").write_text("# Child\n", encoding="utf-8")
			(kernel / "index.md").write_text(
				"# Kernel\n<!--\n## 阅读入口\n-->\n~~~markdown\n## 使用边界\n~~~\n"
				"## API Reference\n[API](../reference/api/kernel.md)\n",
				encoding="utf-8",
			)
			(standard / "index.md").write_text(
				"# Standard\n## API Reference\n[API](../reference/api/standard.md)\n",
				encoding="utf-8",
			)

			errors = check_docs_quality.check_section_entry_templates(root)
			self.assertEqual(len(errors), 1)
			self.assertIn("## 阅读入口", errors[0])
			self.assertIn("## 使用边界", errors[0])

			(kernel / "index.md").write_text(
				"# Kernel\n## 阅读入口\n- [Child](child.md)\n## 使用边界\nBoundary.\n"
				"## API Reference\n[API](../reference/api/kernel.md)\n",
				encoding="utf-8",
			)
			self.assertEqual(check_docs_quality.check_section_entry_templates(root), [])


class PublicDocsContractTests(unittest.TestCase):
	def test_unlabelled_fences_do_not_abort_public_entry_diagnostics(self) -> None:
		readme = self._safe_readme() + "\n```\nUnlabelled example.\n```\n"
		self.assertEqual(check_docs_quality.check_readme_quickstart_contracts(readme, readme), [])
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "ASSET_LIBRARY.md").write_text("```\nUnlabelled.\n```\n", encoding="utf-8")
			errors = check_docs_quality.check_public_entry_contracts(root)
			self.assertTrue(any("canonical long description" in error for error in errors))

	def _safe_readme(self) -> str:
		return '''# GF

```gdscript
extends Node

func _ready() -> void:
	if not await Gf.register_model(PlayerModel.new()):
		return
	if not await Gf.register_utility(GFStorageUtility.new()):
		return
	if not await Gf.register_system(BattleSystem.new()):
		return
	if not await Gf.init():
		return
	var player_model := Gf.get_model(PlayerModel) as PlayerModel
	var battle_system := Gf.get_system(BattleSystem) as BattleSystem
	if player_model == null or battle_system == null:
		return
```

```gdscript
class_name GameInstaller
extends GFInstaller

func install(architecture: GFArchitecture, scope: GFAsyncScope) -> void:
	var model_ok := await architecture.register_model_instance(PlayerModel.new())
	if scope.is_cancel_requested():
		return
	if not model_ok:
		architecture.fail_initialization("model")
		return
	var utility_ok := await architecture.register_utility_instance(GFStorageUtility.new())
	if scope.is_cancel_requested():
		return
	if not utility_ok:
		architecture.fail_initialization("utility")
		return
	var system_ok := await architecture.register_system_instance(BattleSystem.new())
	if scope.is_cancel_requested():
		return
	if not system_ok:
		architecture.fail_initialization("system")
```
'''

	def test_readme_quickstarts_require_observed_async_results_and_language_parity(self) -> None:
		readme = self._safe_readme()
		self.assertEqual(
			check_docs_quality.check_readme_quickstart_contracts(readme, readme),
			[],
		)

		unsafe = readme.replace("if not await Gf.init():", "await Gf.init()")
		errors = check_docs_quality.check_readme_quickstart_contracts(unsafe, readme)
		self.assertTrue(any("identical" in error for error in errors))
		self.assertTrue(any("if not await Gf.init()" in error for error in errors))

	def test_public_entry_contracts_follow_machine_defaults_and_task_boundaries(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)

			def write(relative_path: str, text: str) -> None:
				path = root / relative_path
				path.parent.mkdir(parents=True, exist_ok=True)
				path.write_text(text, encoding="utf-8")

			readme = self._safe_readme()
			readme += "\n[Uninstall](docs/zh/overview/quickstart/uninstall.md)\n"
			write("README.md", readme)
			write("README.zh.md", readme)
			write(
				"ASSET_STORE.md",
				"A project installer does not replace checking the awaited result.\n",
			)
			write(
				"ASSET_LIBRARY.md",
				"- Description:\n\n```text\nGF Framework is concise.\n```\n",
			)
			write(
				"docs/zh/extensions/installation.md",
				(
					"`GFExtensionPreset` 只写本地扩展启用设置，不下载、更新、"
					"卸载或覆盖文件；例如 `gf.save`。\n"
				),
			)
			write(
				"docs/zh/overview/quickstart/uninstall.md",
				(
					"先禁用插件，再删除文件。只移除由 GF 插件登记的 `Gf` AutoLoad，"
					"不会删除同名但不指向 GF 的 AutoLoad。保留 `.gf/packages.lock.json`；"
					"package 卸载不是完整插件卸载。失败时恢复同一版本。\n"
				),
			)
			write(
				"docs/zh/overview/quickstart/install-autoload.md",
				(
					"`gf-framework-<version>.zip` 安装 `addons/gf`。\n"
					"`gf-framework-windows-x86_64-<version>.zip` 同时安装 `addons/gf` 和 `addons/gf_native`。\n"
					"已有同版本 GF 时可用 `gf-native-windows-x86_64-<version>.zip` 补装 `addons/gf_native`。\n"
					"参见 [Uninstall](uninstall.md) 与 [GF 10 migration](package-manager-migration.md)。\n"
				),
			)
			write(
				"docs/zh/faq.md",
				"# FAQ\n\n## 按主题查找\n\n[Uninstall](overview/quickstart/uninstall.md)\n",
			)
			write("docs/maintainers/index.md", "GF 内置可选扩展默认关闭。\n")
			write(
				"addons/gf/extensions/save/gf_extension.json",
				json.dumps({"id": "gf.save", "enabled_by_default": False}),
			)

			self.assertEqual(check_docs_quality.check_public_entry_contracts(root), [])

			write("docs/maintainers/index.md", "GF 内置扩展默认随 GF 启用。\n")
			errors = check_docs_quality.check_public_entry_contracts(root)
			self.assertTrue(any("derive the all-disabled" in error for error in errors))
			self.assertTrue(any("contradicts" in error for error in errors))


class CoverageEvidenceTests(unittest.TestCase):
	def test_explicit_example_roots_must_exist_as_directories(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			docs_root = root / "docs"
			tests_root = root / "tests"
			docs_root.mkdir()
			tests_root.mkdir()
			self.assertTrue(generate_api_coverage_matrix.build_matrix([], docs_root, tests_root, [])["input_complete"])
			file_root = root / "file.txt"
			file_root.write_text("file", encoding="utf-8")
			for example in (root / "missing", file_root):
				with self.subTest(example=example.name):
					with self.assertRaises(generate_api_coverage_matrix.CoverageInputError):
						generate_api_coverage_matrix.build_matrix([], docs_root, tests_root, [example])

	def test_identifier_hits_do_not_accept_substrings(self) -> None:
		files = [
			generate_api_coverage_matrix.make_text_record("fixture.gd", "GFRunnerExtra rerun"),
		]
		self.assertEqual(generate_api_coverage_matrix.find_class_hits(files, ["GFRunner"]), [])
		self.assertEqual(
			generate_api_coverage_matrix.find_member_hits(files, ["GFRunnerExtra"], ["run"]),
			[],
		)

	def test_input_budget_and_utf8_errors_fail_closed(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "large.md").write_text("12345", encoding="utf-8")
			budget = generate_api_coverage_matrix.CoverageReadBudget(
				max_files=10,
				max_total_bytes=10,
				max_file_bytes=4,
			)
			with self.assertRaises(generate_api_coverage_matrix.CoverageInputError):
				generate_api_coverage_matrix.collect_text_files(root, {".md"}, budget=budget)

			(root / "large.md").unlink()
			(root / "invalid.md").write_bytes(b"\xff")
			with self.assertRaises(generate_api_coverage_matrix.CoverageInputError):
				generate_api_coverage_matrix.collect_text_files(
					root,
					{".md"},
					budget=generate_api_coverage_matrix.CoverageReadBudget(),
				)

	def test_directory_enumeration_is_bounded_even_for_irrelevant_files(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "first.bin").write_bytes(b"x")
			(root / "second.bin").write_bytes(b"x")
			budget = generate_api_coverage_matrix.CoverageReadBudget(max_entries=1)
			with self.assertRaises(generate_api_coverage_matrix.CoverageInputError):
				generate_api_coverage_matrix.collect_text_files(
					root,
					{".md"},
					budget=budget,
				)

	def test_external_example_paths_are_redacted_and_roots_are_deduplicated(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "example.gd").write_text("GFExample", encoding="utf-8")
			records = generate_api_coverage_matrix.collect_text_files(
				root,
				{".gd"},
				budget=generate_api_coverage_matrix.CoverageReadBudget(),
				display_prefix="examples/0",
			)
			self.assertEqual(records[0]["path"], "examples/0/example.gd")
			self.assertNotIn(temporary_directory, records[0]["path"])
			self.assertEqual(generate_api_coverage_matrix.dedupe_roots([root, root / "."]), [root.resolve()])

	def test_nonstandard_output_root_requires_explicit_opt_in(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "coverage"
			errors = generate_api_coverage_matrix.validate_generated_output_root(root, False)
			self.assertTrue(errors)
			self.assertEqual(generate_api_coverage_matrix.validate_generated_output_root(root, True), [])

	def test_coverage_writer_preserves_existing_tree_when_manifest_validation_fails(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory) / "coverage"
			root.mkdir()
			canary = root / "canary.txt"
			canary.write_text("old", encoding="utf-8")
			with self.assertRaises(ValueError):
				generate_api_coverage_matrix.write_outputs(
					root,
					{"../escape.txt": "new"},
				)
			self.assertEqual(canary.read_text(encoding="utf-8"), "old")
			self.assertEqual(sorted(path.name for path in root.iterdir()), ["canary.txt"])


class ClasslessProtectedOverrideOwnerTests(unittest.TestCase):
	BASE = """## Shared contract.
## @api public
class_name ContractBase
extends RefCounted
## Read a value.
## @api protected
## @param index: Requested position.
## @return: The requested value.
func _read(index: int = 0) -> int:
	return index
"""
	CHILD = """extends ContractBase
## Read through the existing hook.
## @api protected
## @param position: Requested position.
## @return: The requested value.
func _read(position: int = 1) -> int:
	return position
"""

	def parse(self, source: str, name: str) -> gdscript_api_parser.ApiScript:
		return gdscript_api_parser.parse_gdscript_source(source, f"addons/gf/{name}.gd")

	def test_classless_protected_override_preserves_only_the_base_public_projection(self) -> None:
		base = self.parse(self.BASE, "base")
		child = self.parse(self.CHILD, "child")
		owners = gf_api_owners.select_api_owners([child, base], ())
		self.assertEqual([(owner.name, owner.script.path) for owner in owners], [("ContractBase", base.path)])
		self.assertEqual(owners[0].script.methods[0].signature, base.methods[0].signature)
		self.assertEqual(child.methods[0].docs.tags["api"], ["protected"])

	def test_named_intermediate_and_inner_class_prove_existing_hooks(self) -> None:
		base = self.parse(self.BASE, "base")
		intermediate = self.parse("## @api framework_internal\nclass_name Middle\nextends ContractBase\n", "middle")
		child = self.parse(self.CHILD.replace("extends ContractBase", "extends Middle"), "child")
		self.assertEqual(len(gf_api_owners.select_api_owners([child, intermediate, base], ())), 1)
		container = self.parse(
			"## @api framework_internal\nclass_name Container\nextends RefCounted\n"
			"## @api framework_internal\nclass Hook:\n"
			"\t## @api protected\n\tfunc _read(index: int = 0) -> int:\n\t\treturn index\n",
			"container",
		)
		child = self.parse(self.CHILD.replace("extends ContractBase", "extends Container.Hook"), "child")
		self.assertEqual(gf_api_owners.select_api_owners([child, container], ()), [])

	def test_existing_editor_command_overrides_do_not_create_public_owners(self) -> None:
		paths = [
			"addons/gf/kernel/editor/gf_editor_command.gd",
			"addons/gf/kernel/editor/gf_editor_property_batch_command.gd",
			"addons/gf/kernel/editor/workspace/gf_workspace_route_command.gd",
			"addons/gf/tools/asset_browser/editor/gf_asset_catalog_edit_command.gd",
		]
		scripts = [gdscript_api_parser.parse_gdscript_file(ROOT / path, ROOT / "addons/gf", ROOT) for path in paths]
		self.assertEqual([[member.name for member in script.methods if gdscript_api_parser.visibility_of(member.docs) == "protected"] for script in scripts[2:]], [["_do_it"], ["_do_it", "_undo_it"]])
		owners = gf_api_owners.select_api_owners(scripts, ())
		self.assertEqual([owner.script.path for owner in owners], paths[:2])

	def test_unproven_classless_public_surface_still_fails_closed(self) -> None:
		cases = {
			"unknown base": (self.BASE, self.CHILD.replace("extends ContractBase", "extends MissingBase")),
			"comment fake base": (self.BASE, self.CHILD.replace("extends ContractBase", "extends RefCounted # extends ContractBase")),
			"unparsed path": (self.BASE, self.CHILD.replace("extends ContractBase", 'extends "res://addons/gf/base.gd"')),
			"new hook": (self.BASE, self.CHILD.replace("_read", "_new_hook")),
			"public promotion": (self.BASE, self.CHILD.replace("@api protected", "@api public")),
			"private base": (self.BASE.replace("@api protected", "@api private"), self.CHILD),
			"internal base": (self.BASE.replace("@api protected", "@api framework_internal"), self.CHILD),
			"public base": (self.BASE.replace("@api protected", "@api public"), self.CHILD),
			"duplicate base api": (self.BASE.replace("@api protected", "@api protected\n## @api private"), self.CHILD),
			"duplicate child api": (self.BASE, self.CHILD.replace("@api protected", "@api protected\n## @api private")),
			"static child": (self.BASE, self.CHILD.replace("func _read", "static func _read")),
			"static base": (self.BASE.replace("func _read", "static func _read"), self.CHILD),
			"property": (self.BASE, "extends ContractBase\n## @api protected\nvar _read: int = 0\n"),
			"signal": (self.BASE, "extends ContractBase\n## @api protected\nsignal _read\n"),
			"constant": (self.BASE, "extends ContractBase\n## @api protected\nconst _read: int = 0\n"),
			"fake class name": (self.BASE.replace("class_name ContractBase", "# class_name ContractBase"), self.CHILD),
		}
		for name, (base_source, child_source) in cases.items():
			with self.subTest(case=name):
				with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
					gf_api_owners.select_api_owners([self.parse(base_source, "base"), self.parse(child_source, "child")], ())

	def test_cycles_and_ambiguous_class_names_cannot_prove_protection(self) -> None:
		base = self.parse(self.BASE.replace("extends RefCounted", "extends Middle"), "base")
		middle = self.parse("## @api framework_internal\nclass_name Middle\nextends ContractBase\n", "middle")
		child = self.parse(self.CHILD, "child")
		with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
			gf_api_owners.select_api_owners([base, middle, child], ())
		with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
			gf_api_owners.select_api_owners([self.parse(self.BASE, "base"), self.parse(self.BASE, "duplicate"), child], ())


class MarkdownGenerationTests(unittest.TestCase):
	def test_reference_coverage_ignores_heading_and_anchor_inside_signature(self) -> None:
		member = gdscript_api_parser.ApiMember(
			kind="const", name="MARKDOWN", line=1, docs=api_docs("public"),
			signature='const MARKDOWN = """\n# Guide\n<a id="member-fake"></a>\n"""',
		)
		owner = gdscript_api_parser.ApiClass(
			name="PayloadOwner", path="addons/gf/payload_owner.gd", module="kernel",
			extends="RefCounted", line=1, docs=api_docs("public"), constants=[member],
		)
		catalog = generate_api_reference.render_catalog_files([owner], ROOT / "addons/gf")
		reference = generate_api_reference.render_reference_files([owner], catalog["index.xml"])
		with contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(generate_api_reference.check_reference_coverage([owner], reference, report_success=False), 0)

	def test_reference_member_keeps_export_hints(self) -> None:
		member = gdscript_api_parser.ApiMember(
			kind="property", name="gain", signature="var gain: float = 0.0", line=1,
			docs=api_docs("public"), decorators=["@export_range(-80.0, 24.0, 0.1)"],
		)
		lines: list[str] = []
		generate_api_reference.append_member_group_markdown(lines, "properties", [member])
		self.assertIn("@export_range(-80.0, 24.0, 0.1)\nvar gain: float = 0.0", "\n".join(lines))

	def test_ai_coverage_keeps_prose_after_long_fence_and_ignores_fake_close(self) -> None:
		text = "````gdscript\n```\nHiddenOwner\n````still_code\nStillHiddenOwner\n````\nVisibleOwner\n"
		visible = generate_ai_api.visible_markdown_text(text)
		self.assertIn("VisibleOwner", visible)
		self.assertNotIn("HiddenOwner", visible)
		self.assertNotIn("StillHiddenOwner", visible)

	def test_partial_source_collection_only_requires_contained_autoload_contracts(self) -> None:
		extension_owners = gf_api_owners.collect_api_owners(
			ROOT / "addons/gf/extensions",
			ROOT,
		)
		self.assertTrue(extension_owners)
		self.assertFalse(any(owner.kind == "autoload" for owner in extension_owners))
		partial_payload = json.loads(generate_ai_api.render_outputs(
			extension_owners,
			ROOT / "addons/gf/extensions",
		)["api.json"])
		self.assertEqual(partial_payload["schema_version"], 4)
		self.assertEqual(partial_payload["autoload_count"], 0)

		full_owners = gf_api_owners.collect_api_owners(ROOT / "addons/gf", ROOT)
		self.assertEqual(
			[owner.name for owner in full_owners if owner.kind == "autoload"],
			["Gf"],
		)
		self.assertEqual(
			gf_api_owners._autoload_contracts_within_source_root(
				ROOT / "addons/gf/kernel",
				ROOT,
				(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
			),
			(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
		)
		outside_contract = gf_api_owners.ApiAutoloadContract(
			name="Outside",
			source_path="addons/outside.gd",
			resource_path="res://addons/outside.gd",
			package_id="gf.outside",
			registration_script_path="addons/outside_registration.gd",
			runtime_resolver_script_path="addons/outside_runtime.gd",
		)
		self.assertEqual(
			gf_api_owners._autoload_contracts_within_source_root(
				ROOT / "addons/gf",
				ROOT,
				(outside_contract,),
			),
			(outside_contract,),
		)

	def test_classless_api_owner_selection_is_explicit_and_fails_closed(self) -> None:
		public_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="run",
			signature="func run() -> void:",
			line=1,
			docs=api_docs("public"),
		)
		unknown = gdscript_api_parser.ApiScript(
			path="addons/gf/unknown_singleton.gd",
			module="kernel",
			extends="Node",
			methods=[public_method],
		)
		with self.assertRaisesRegex(ValueError, "no controlled owner contract"):
			gf_api_owners.select_api_owners([unknown], ())

		known = gdscript_api_parser.parse_gdscript_file(
			ROOT / gf_api_owners.GF_AUTOLOAD_CONTRACT.source_path,
			ROOT / "addons/gf",
			ROOT,
		)
		owners = gf_api_owners.select_api_owners(
			[known],
			(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
		)
		self.assertEqual([(owner.kind, owner.name) for owner in owners], [("autoload", "Gf")])
		self.assertEqual([member.name for member in owners[0].script.methods][:2], [
			"has_architecture",
			"create_architecture",
		])
		self.assertEqual(len(owners[0].script.methods), 65)
		self.assertEqual(len(owners[0].script.constants), 3)
		self.assertEqual(len(owners[0].script.properties), 1)
		with self.assertRaisesRegex(ValueError, "contract is stale"):
			gf_api_owners.select_api_owners([], (gf_api_owners.GF_AUTOLOAD_CONTRACT,))

	def test_controlled_autoload_registration_and_package_identity_fail_closed(self) -> None:
		known = gdscript_api_parser.parse_gdscript_file(
			ROOT / gf_api_owners.GF_AUTOLOAD_CONTRACT.source_path,
			ROOT / "addons/gf",
			ROOT,
		)
		owners = gf_api_owners.select_api_owners(
			[known],
			(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
		)
		gf_api_owners.validate_controlled_autoloads(
			owners,
			ROOT,
			(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
		)
		self.assertTrue(gf_api_owners._uses_controlled_autoload_registration_call(
			"plugin.add_autoload_singleton(\n\tAUTOLOAD_NAME,\n\tAUTOLOAD_PATH\n)\n"
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			"# plugin.add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)\n"
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			'var text := "add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)"\n'
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			"func add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH):\n\tpass\n"
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			"signal add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)\n"
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			"other.plugin.add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)\n"
		))
		self.assertFalse(gf_api_owners._uses_controlled_autoload_registration_call(
			"plugin.add_autoload_singleton(OTHER_NAME, AUTOLOAD_PATH)\n"
		))

		path = gf_api_owners.GF_AUTOLOAD_CONTRACT.source_path
		package_records = [
			{"id": "gf.kernel", "kind": "kernel", "paths": [path]},
			{"id": "gf.extension.duplicate", "kind": "extension", "paths": [path]},
		]
		with self.assertRaisesRegex(ValueError, "exactly one package"):
			gf_api_owners.resolve_api_owner_packages(owners, package_records, ROOT)

	def test_class_and_autoload_owner_names_cannot_collide(self) -> None:
		autoload_script = gdscript_api_parser.parse_gdscript_file(
			ROOT / gf_api_owners.GF_AUTOLOAD_CONTRACT.source_path,
			ROOT / "addons/gf",
			ROOT,
		)
		class_script = gdscript_api_parser.ApiScript(
			path="addons/gf/kernel/core/gf_class.gd",
			module="kernel",
			class_name="Gf",
			docs=api_docs("public"),
		)
		with self.assertRaisesRegex(ValueError, "collision across owner kinds"):
			gf_api_owners.select_api_owners(
				[autoload_script, class_script],
				(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
			)

	def test_autoload_owner_has_distinct_catalog_and_reference_identity(self) -> None:
		script = gdscript_api_parser.parse_gdscript_file(
			ROOT / gf_api_owners.GF_AUTOLOAD_CONTRACT.source_path,
			ROOT / "addons/gf",
			ROOT,
		)
		selected_owner = gf_api_owners.select_api_owners(
			[script],
			(gf_api_owners.GF_AUTOLOAD_CONTRACT,),
		)[0]
		owner = gf_api_owners.ApiOwner(
			selected_owner.kind,
			selected_owner.name,
			selected_owner.script,
			"gf.kernel",
		)
		catalog = generate_api_reference.render_catalog_files(
			[],
			ROOT / "addons/gf",
			[owner],
		)
		self.assertIn('schemaVersion="3"', catalog["index.xml"])
		self.assertIn('autoloadCount="1"', catalog["index.xml"])
		self.assertIn('<autoload name="Gf"', catalog["index.xml"])
		self.assertIn('packageId="gf.kernel"', catalog["autoloads/Gf.xml"])
		self.assertNotIn("classes/Gf.xml", catalog)

		reference = generate_api_reference.render_reference_files(
			[],
			catalog["index.xml"],
			[owner],
		)
		self.assertIn("autoloads/Gf.md", reference)
		self.assertIn("Owner 类型：`autoload`", reference["autoloads/Gf.md"])
		self.assertIn(
			'<a id="member-gf-methods-has_architecture"></a>',
			reference["autoloads/Gf.md"],
		)
		with contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(
				generate_api_reference.check_reference_coverage(
					[],
					reference,
					report_success=False,
					api_autoloads=[owner],
				),
				0,
			)

	def test_reference_without_autoloads_has_no_dangling_owner_index(self) -> None:
		owner = gdscript_api_parser.ApiClass(
			name="PartialOwner",
			path="addons/gf/extensions/partial_owner.gd",
			module="extensions",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
		)
		catalog = generate_api_reference.render_catalog_files(
			[owner],
			ROOT / "addons/gf/extensions",
		)
		reference = generate_api_reference.render_reference_files(
			[owner],
			catalog["index.xml"],
		)
		self.assertNotIn("autoloads/index.md", reference)
		self.assertNotIn("autoloads/index.md", reference["index.md"])
		with contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(
				generate_api_reference.check_reference_coverage(
					[owner],
					reference,
					report_success=False,
				),
				0,
			)

	def test_parameter_table_cells_escape_markdown_structure(self) -> None:
		lines: list[str] = []
		generate_api_reference.append_params(
			lines,
			gdscript_api_parser.ApiDocs(tags={"param": ["value: pipe | tick ` and\nnewline"]}),
		)
		self.assertIn("| `value` | pipe \\| tick \\` and newline |", lines)

	def test_member_code_fence_outgrows_backticks_in_signature(self) -> None:
		member = gdscript_api_parser.ApiMember(
			kind="const",
			name="MARKDOWN",
			signature='const MARKDOWN: String = "```"',
			line=1,
			docs=api_docs("public"),
		)
		lines: list[str] = []
		generate_api_reference.append_member_group_markdown(
			lines,
			"constants",
			[member],
		)
		self.assertIn("````gdscript", lines)
		self.assertEqual(lines.count("````"), 1)
		owner = gdscript_api_parser.ApiClass(
			name="MarkdownOwner",
			path="addons/gf/markdown_owner.gd",
			module="kernel",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
			constants=[member],
		)
		summary_lines: list[str] = []
		generate_api_reference.append_member_summary_markdown(summary_lines, owner, 2)
		self.assertTrue(
			any('```` const MARKDOWN: String = "```" ````' in line for line in summary_lines)
		)

	def test_coverage_requires_the_exact_owner_member_anchor(self) -> None:
		shared_signature = "func run() -> void:"
		top_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="run",
			signature=shared_signature,
			line=1,
			docs=api_docs("public"),
		)
		inner_method = gdscript_api_parser.ApiMember(
			kind="method",
			name="run",
			signature=shared_signature,
			line=2,
			docs=api_docs("public"),
		)
		inner = gdscript_api_parser.ApiClass(
			name="Inner",
			owner="Owner",
			path="addons/gf/owner.gd",
			module="kernel",
			extends="RefCounted",
			line=2,
			docs=api_docs("public"),
			methods=[inner_method],
		)
		owner = gdscript_api_parser.ApiClass(
			name="Owner",
			path="addons/gf/owner.gd",
			module="kernel",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
			methods=[top_method],
			inner_classes=[inner],
		)
		catalog = generate_api_reference.render_catalog_files([owner], ROOT / "addons/gf")
		reference = generate_api_reference.render_reference_files([owner], catalog["index.xml"])
		top_anchor = (
			'<a id="'
			+ generate_api_reference.member_anchor_id(owner, "methods", top_method)
			+ '"></a>\n'
		)
		reference["classes/Owner.md"] = reference["classes/Owner.md"].replace(
			top_anchor,
			"",
			1,
		)
		with contextlib.redirect_stdout(io.StringIO()):
			coverage_status = generate_api_reference.check_reference_coverage(
				[owner],
				reference,
				report_success=False,
			)
		self.assertEqual(coverage_status, 1)

	def test_duplicate_and_anchor_colliding_owners_fail_before_render(self) -> None:
		first = gdscript_api_parser.ApiClass(
			name="Owner",
			path="addons/gf/first.gd",
			module="kernel",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
		)
		duplicate = gdscript_api_parser.ApiClass(
			name="Owner",
			path="addons/gf/second.gd",
			module="kernel",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
		)
		with self.assertRaisesRegex(ValueError, "duplicate API owner"):
			generate_api_reference.render_catalog_files(
				[first, duplicate],
				ROOT / "addons/gf",
			)

		upper_inner = gdscript_api_parser.ApiClass(
			name="Inner",
			owner="Container",
			path="addons/gf/container.gd",
			module="kernel",
			extends="RefCounted",
			line=2,
			docs=api_docs("public"),
		)
		lower_inner = gdscript_api_parser.ApiClass(
			name="inner",
			owner="Container",
			path="addons/gf/container.gd",
			module="kernel",
			extends="RefCounted",
			line=3,
			docs=api_docs("public"),
		)
		container = gdscript_api_parser.ApiClass(
			name="Container",
			path="addons/gf/container.gd",
			module="kernel",
			extends="RefCounted",
			line=1,
			docs=api_docs("public"),
			inner_classes=[upper_inner, lower_inner],
		)
		with self.assertRaisesRegex(ValueError, "portable identity collision"):
			generate_api_reference.render_catalog_files(
				[container],
				ROOT / "addons/gf",
			)

	def test_generated_reference_link_graph_rejects_missing_targets_and_anchors(self) -> None:
		errors = generate_api_reference.validate_generated_reference_links({
			"index.md": (
				"# Index\n\n"
				"[Missing page](missing.md)\n\n"
				"[Missing anchor](page.md#missing)\n"
			),
			"page.md": "# Page\n",
		})
		self.assertEqual(len(errors), 2)
		self.assertTrue(any("target is missing" in error for error in errors))
		self.assertTrue(any("anchor is missing" in error for error in errors))


if __name__ == "__main__":
	unittest.main()
