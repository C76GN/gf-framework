## 测试 GFJsonDocumentReader 的公开有界 JSON object 读取契约。
extends GutTest


# --- 常量 ---

const READER_PATH: String = "res://addons/gf/kernel/core/gf_json_document_reader.gd"
const RES_FIXTURE_PATH: String = "res://tests/gf_core/tmp_json_document_reader.json"
const USER_FIXTURE_PATH: String = "user://gf_json_document_reader.json"
const EXTENSION_READER = preload("res://addons/gf/kernel/extension/gf_extension_json_file_reader.gd")
const REPORT_KEYS: Array[String] = [
	"data",
	"error",
	"error_code",
	"error_kind",
	"max_bytes",
	"max_depth",
	"max_nodes",
	"max_string_chars",
	"ok",
	"size_bytes",
	"source_path",
]
const INTERNAL_DIGEST_REPORT_KEYS: Array[String] = [
	"content_sha256",
	"data",
	"error",
	"error_code",
	"error_kind",
	"max_bytes",
	"max_depth",
	"max_nodes",
	"max_string_chars",
	"ok",
	"size_bytes",
	"source_path",
]


# --- GUT 生命周期方法 ---

func after_each() -> void:
	_remove_fixture(RES_FIXTURE_PATH)
	_remove_fixture(USER_FIXTURE_PATH)


# --- 测试用例 ---

func test_empty_document_is_complete_for_hashing_even_when_parsing_fails() -> void:
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var options: Dictionary = { "include_content_sha256": true }
	var empty: PackedByteArray = PackedByteArray()
	_write_text_fixture(USER_FIXTURE_PATH, "")
	for report: Dictionary in [
		GFJsonDocumentReader.read_file(
			USER_FIXTURE_PATH,
			root,
			options
		),
		GFJsonDocumentReader.parse_bytes(
			empty,
			root,
			options
		),
		GFJsonDocumentReader.parse_text(
			"",
			root,
			options
		),
	]:
		assert_eq(
			_option_string(report, "error_kind"),
			"parse_failed"
		)
		assert_eq(
			_option_string(report, "error_code"),
			"parse_failed"
		)
		assert_eq(
			_option_int(report, "size_bytes"),
			0
		)
		assert_eq(
			_option_string(report, "content_sha256"),
			"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
		)
	assert_false(GFJsonDocumentReader.parse_bytes(empty, root).has("content_sha256"))


func test_read_status_checks_actual_length_even_at_eof() -> void:
	assert_eq(
		GFJsonDocumentReader._read_failure_code(
			0,
			0,
			0,
			OK
		),
		""
	)
	assert_eq(
		GFJsonDocumentReader._read_failure_code(
			5,
			5,
			5,
			ERR_FILE_EOF
		),
		""
	)
	assert_eq(
		GFJsonDocumentReader._read_failure_code(
			5,
			5,
			3,
			ERR_FILE_EOF
		),
		"file_changed"
	)
	assert_eq(
		GFJsonDocumentReader._read_failure_code(
			5,
			6,
			5,
			OK
		),
		"file_changed"
	)
	assert_eq(
		GFJsonDocumentReader._read_failure_code(
			5,
			3,
			3,
			ERR_FILE_CANT_READ
		),
		"file_read_failed"
	)


func test_error_codes_and_precedence_are_shared_across_entries() -> void:
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var cases: Array[Array] = [
		[
			"{}",
			"",
			"",
			{},
		],
		[
			"{}",
			"invalid_options",
			"unknown_option",
			{ "other": true },
		],
		[
			"{}",
			"invalid_options",
			"invalid_policy",
			{ "exact_integers": 42 },
		],
		[
			"{}",
			"invalid_options",
			"invalid_budget",
			{ "max_bytes": 0 },
		],
		[
			"{}",
			"payload_too_large",
			"byte_limit",
			{ "max_bytes": 1 },
		],
		[
			'{"x":[]}',
			"nesting_too_deep",
			"nesting_depth_limit",
			{ "max_depth": 1 },
		],
		[
			'{"x":1}',
			"too_many_nodes",
			"node_limit",
			{ "max_nodes": 2 },
		],
		[
			'{"xx":0}',
			"string_too_long",
			"string_length_limit",
			{ "max_string_chars": 1 },
		],
		[
			'{"a":"\\u0000"}',
			"parse_failed",
			"escaped_nul_character",
			{},
		],
		[
			'{"x":1,"x":}',
			"parse_failed",
			"parse_failed",
			{},
		],
		[
			'{"x":1,"\\u0078":}',
			"parse_failed",
			"parse_failed",
			{ "max_nodes": 4 },
		],
		[
			'{"x":1,"x":2,',
			"parse_failed",
			"parse_failed",
			{},
		],
		[
			'[{"x":1,"x":2}]',
			"invalid_root_type",
			"invalid_root_type",
			{},
		],
		[
			'{"x":1,"\\u0078":2}',
			"duplicate_member",
			"duplicate_member",
			{},
		],
		[
			'{"x":1,"x":2,"n":1e309}',
			"parse_failed",
			"number_not_finite",
			{},
		],
		[
			'{"a":1,"b":}',
			"parse_failed",
			"parse_failed",
			{ "max_nodes": 4 },
		],
		[
			'{"a":1,"b":?}',
			"parse_failed",
			"parse_failed",
			{ "max_nodes": 4 },
		],
		[
			'{"a":1"b":2}',
			"parse_failed",
			"parse_failed",
			{},
		],
		[
			'{"a":1 "b":2}',
			"parse_failed",
			"parse_failed",
			{},
		],
		[
			'{"a":1.5e1"b":2}',
			"parse_failed",
			"parse_failed",
			{},
		],
		[
			'{"n":1e}',
			"parse_failed",
			"invalid_number",
			{},
		],
		[
			'{"n":1.}',
			"parse_failed",
			"invalid_number",
			{},
		],
		[
			'{"n":01}',
			"parse_failed",
			"invalid_number",
			{},
		],
		[
			'{"n":1e99999}',
			"parse_failed",
			"number_unrepresentable",
			{},
		],
	]
	for row: Array in cases:
		var source: String = row[0]
		var expected_kind: String = row[1]
		var expected_code: String = row[2]
		var overrides: Dictionary = row[3]
		_write_text_fixture(USER_FIXTURE_PATH, source)
		for exact: bool in [false, true]:
			var options: Dictionary = { "exact_integers": exact, "reject_duplicate_members": true }
			options.merge(overrides, true)
			for report: Dictionary in [
				GFJsonDocumentReader.read_file(
					USER_FIXTURE_PATH,
					root,
					options
				),
				GFJsonDocumentReader.parse_bytes(
					source.to_utf8_buffer(),
					root,
					options
				),
				GFJsonDocumentReader.parse_text(
					source,
					root,
					options
				),
			]:
				assert_eq(
					_option_string(report, "error_kind"),
					expected_kind,
					source
				)
				assert_eq(
					_option_string(
						report,
						"error_code",
						"missing"
					),
					expected_code,
					source
				)
				assert_eq(
					_option_bool(report, "ok"),
					expected_code == "",
					source
				)
				if expected_code != "":
					var empty: bool = report.data == null
					assert_true(empty)
				if expected_code == "parse_failed" and overrides.has("max_nodes"):
					assert_false(
						_option_string(report, "error").contains("max_nodes"),
						source
					)
				if exact and expected_code == "duplicate_member":
					assert_eq(
						_option_string(report, "pointer"),
						"/x"
					)
					assert_false(_option_dictionary(report, "span").is_empty())


func test_exact_duplicate_keeps_first_location_and_yields_to_overflow() -> void:
	var options: Dictionary = { "exact_integers": true, "reject_duplicate_members": true }
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var report: Dictionary = GFJsonDocumentReader.parse_text(
		'{"a/b":{"~":0,"~":1},"a/b":true}',
		root,
		options
	)
	assert_eq(
		_option_string(report, "pointer"),
		"/a~1b/~0"
	)
	var overflow: Dictionary = GFJsonDocumentReader.parse_text(
		'{"a":0,"a":1,"n":9223372036854775808}',
		root,
		options
	)
	assert_eq(
		_option_string(overflow, "error_code"),
		"integer_out_of_range"
	)
	assert_eq(
		_option_string(overflow, "pointer"),
		"/n"
	)


func test_long_runs_and_dense_escapes_preserve_decoded_values_and_error_spans() -> void:
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var run: String = "界".repeat(8192)
	var encoded: String = run + '\\n\\t\\ud83d\\ude00'.repeat(128) + run
	var decoded: String = run + "\n\t😀".repeat(128) + run
	for exact: bool in [false, true]:
		var report: Dictionary = GFJsonDocumentReader.parse_text(
			'{"s":"' + encoded + '"}',
			root,
			{ "exact_integers": exact, "max_string_chars": decoded.length() }
		)
		assert_eq(
			_option_dictionary(report, "data"),
			{ "s": decoded }
		)
	var prefix: String = '"s":0,"s":"' + encoded + '","x":[{"a/b":'
	var options: Dictionary = { "exact_integers": true, "reject_duplicate_members": true }
	var failure: Dictionary = GFJsonDocumentReader.parse_text(
		"{\r\n" + prefix + "9223372036854775808}]}",
		root,
		options
	)
	assert_eq(
		_option_string(failure, "error_code"),
		"integer_out_of_range"
	)
	assert_eq(
		_option_string(failure, "pointer"),
		"/x/0/a~1b"
	)
	var span: Dictionary = _option_dictionary(failure, "span")
	assert_eq(
		_option_int(span, "line"),
		2
	)
	assert_eq(
		_option_int(span, "column"),
		prefix.length() + 1
	)


func test_ascii_blocks_and_long_string_boundaries_keep_scalar_checks() -> void:
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	for size: int in [
		63,
		64,
		65,
		128,
		8192,
	]:
		var run: String = "界".repeat(size)
		var prefix: String = '{"name":"' + run
		var source: String = prefix + '\\ud83d\\ude00' + run + '"}'
		var options: Dictionary = { "max_string_chars": size * 2 + 1, "reject_duplicate_members": true }
		var valid: Dictionary = GFJsonDocumentReader.parse_bytes(
			source.to_utf8_buffer(),
			root,
			options
		)
		assert_eq(
			_option_dictionary(valid, "data"),
			{ "name": run + "😀" + run }
		)
		options.max_string_chars = size * 2
		var limited: Dictionary = GFJsonDocumentReader.parse_text(
			source,
			root,
			options
		)
		assert_eq(
			_option_string(limited, "error_code"),
			"string_length_limit"
		)
		for tail: String in [
			"\n",
			"\\u0000",
			"\\udc00",
			"\\q",
		]:
			var invalid: Dictionary = GFJsonDocumentReader.parse_text(
				prefix + tail + '"}',
				root
			)
			assert_eq(
				_option_string(invalid, "error_kind"),
				"parse_failed"
			)
	for position: int in 16:
		var bytes: PackedByteArray = ("a".repeat(64) + "🌙").to_utf8_buffer()
		assert_true(GFUtf8.is_valid(bytes))
		bytes[32 + position] = 0xff
		assert_false(GFUtf8.is_valid(bytes))
		bytes[0] = 0
		var both: Dictionary = GFJsonDocumentReader.parse_bytes(bytes, root)
		assert_eq(
			_option_string(both, "error_code"),
			"raw_nul_byte"
		)


func test_bytes_and_file_share_encoding_budgets_and_digest() -> void:
	var root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var inputs: Array[PackedByteArray] = [
		'{"a":9223372036854775807}'.to_utf8_buffer(),
		'{"a":1,"\\u0061":2}'.to_utf8_buffer(),
		'{"k":"\\ud83d\\ude00"}'.to_utf8_buffer(),
		PackedByteArray(
			[
				123,
				125,
				0,
			]
		),
		PackedByteArray(
			[
				0xed,
				0xa0,
				0x80,
			]
		),
	]
	for bytes: PackedByteArray in inputs:
		_write_bytes_fixture(USER_FIXTURE_PATH, bytes)
		var options: Dictionary = {
			"max_bytes": bytes.size(),
			"reject_duplicate_members": true,
			"include_content_sha256": true,
			"exact_integers": true,
		}
		var file: Dictionary = GFJsonDocumentReader.read_file(
			USER_FIXTURE_PATH,
			root,
			options
		)
		var memory: Dictionary = GFJsonDocumentReader.parse_bytes(
			bytes,
			root,
			options
		)
		var memory_source_path: String = memory.source_path
		assert_eq(memory_source_path, "")
		file.source_path = ""
		assert_eq(memory, file)
		var memory_content_sha256: String = memory.content_sha256
		assert_eq(
			memory_content_sha256,
			FileAccess.get_sha256(USER_FIXTURE_PATH)
		)
		options.max_bytes = bytes.size() - 1
		var over: Dictionary = GFJsonDocumentReader.parse_bytes(
			bytes,
			root,
			options
		)
		var over_error_kind: String = over.error_kind
		assert_eq(over_error_kind, "payload_too_large")
		var over_content_sha256: String = over.content_sha256
		assert_eq(over_content_sha256, "")
	assert_true(GFUtf8.is_valid(PackedByteArray([0])))
	assert_false(GFUtf8.is_valid(PackedByteArray([0xc0, 0x80])))
	assert_false(
		GFUtf8.is_valid(
			PackedByteArray(
				[
					0xf4,
					0x90,
					0x80,
					0x80,
				]
			)
		)
	)


func test_public_json_document_reader_is_available() -> void:
	assert_true(
		ResourceLoader.exists(READER_PATH),
		"gf.kernel 应提供项目运行时与工具可复用的公开有界 JSON object reader。"
	)


func test_parse_text_returns_stable_json_safe_report() -> void:
	var text: String = '{"value":7}'
	var report: Dictionary = GFJsonDocumentReader.parse_text(text, GFJsonDocumentReader.Root.OBJECT)
	var encoded: String = JSON.stringify(report)
	var decoded: Variant = JSON.parse_string(encoded)

	assert_true(
		_option_bool(report, "ok"),
		"合法 object 文本应读取成功。"
	)
	assert_eq(
		_sorted_string_keys(report),
		REPORT_KEYS,
		"报告字段必须保持固定同构。"
	)
	assert_eq(
		_option_dictionary(report, "data"),
		{ "value": 7.0 }
	)
	assert_eq(
		_option_string(report, "source_path"),
		"",
		"文本入口不应伪造来源路径。"
	)
	assert_eq(
		_option_int(report, "size_bytes"),
		text.to_utf8_buffer().size()
	)
	assert_eq(
		_option_string(report, "error_kind"),
		""
	)
	assert_eq(
		_option_string(report, "error"),
		""
	)
	assert_eq(
		_option_int(report, "max_bytes"),
		1048576
	)
	assert_eq(
		_option_int(report, "max_depth"),
		64
	)
	assert_true(
		decoded is Dictionary,
		"报告必须可直接 JSON.stringify/parse 往返。"
	)
	if decoded is Dictionary:
		var decoded_report: Dictionary = decoded
		assert_eq(
			_sorted_string_keys(decoded_report),
			REPORT_KEYS
		)
		assert_true(
			decoded_report["error_kind"] is String,
			"error_kind 必须是 JSON 原生 String。"
		)


func test_unique_members_compare_decoded_names_in_each_object_across_entries() -> void:
	var duplicate_offsets: Dictionary[String, int] = {
		'{"label":1,"label":2}': 11,
		'{"label":1,"\\u006cabel":2}': 11,
		'{"rows":[{"a":0,"a":1}]}': 16,
		'{"":0,"":1}': 6,
		'{"🌙":0,"\\ud83c\\udf19":1}': 7,
		'{"a\\"b":1,"a\\u0022b":2}': 10,
		'{"group":{"id":1},"id":2,"other":{"id":3}}': -1,
		'{"rows":[{"label":1},{"label":2}],"Label":3,"label":4}': -1,
		'{"text":"escaped \\"key\\": and } {[","key":"ok"}': -1,
	}
	for source: String in duplicate_offsets:
		var expected_offset: int = duplicate_offsets[source]
		_write_text_fixture(USER_FIXTURE_PATH, source)
		var digest: Dictionary = GFJsonDocumentReader.read_file(
			USER_FIXTURE_PATH,
			GFJsonDocumentReader.Root.OBJECT,
			{
				"max_bytes": 4096,
				"max_depth": 16,
				"reject_duplicate_members": true,
				"include_content_sha256": true,
			}
		)
		var reports: Array[Dictionary] = [
			GFJsonDocumentReader.parse_text(
				source,
				GFJsonDocumentReader.Root.OBJECT,
				{
					"max_bytes": 4096,
					"max_depth": 16,
					"reject_duplicate_members": true,
				}
			),
			GFJsonDocumentReader.read_file(
				USER_FIXTURE_PATH,
				GFJsonDocumentReader.Root.OBJECT,
				{
					"max_bytes": 4096,
					"max_depth": 16,
					"reject_duplicate_members": true,
				}
			),
			digest,
		]
		var original: Dictionary = GFJsonDocumentReader.parse_text(source, GFJsonDocumentReader.Root.OBJECT)
		assert_true(
			_option_bool(original, "ok"),
			source
		)
		assert_eq(
			_option_string(digest, "content_sha256"),
			source.sha256_text(),
			source
		)
		for report: Dictionary in reports:
			assert_true(
				report.get("ok") is bool,
				source
			)
			assert_true(
				(report.get("data") is Dictionary) if expected_offset < 0 else report.get("data") == null,
				source
			)
			assert_eq(
				_option_bool(report, "ok"),
				expected_offset < 0,
				source
			)
			if expected_offset < 0:
				assert_eq(
					_option_dictionary(report, "data"),
					_option_dictionary(original, "data"),
					source
				)
			else:
				assert_eq(
					_option_dictionary(report, "data"),
					{},
					source
				)
				assert_eq(
					_option_string(report, "error_kind"),
					"duplicate_member",
					source
				)
				assert_eq(
					_option_string(report, "error_code"),
					"duplicate_member",
					source
				)
				assert_string_contains(
					_option_string(report, "error"),
					"offset %d" % expected_offset,
					source
				)


func test_unique_members_preserve_syntax_root_and_budget_failures() -> void:
	var source: String = '{"a":{"b":1},"a":2}'
	var overwritten: Dictionary = GFJsonDocumentReader.parse_text('{"n":1e309,"n":0}', GFJsonDocumentReader.Root.OBJECT)
	assert_eq(
		_option_string(overwritten, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(overwritten, "error_code"),
		"number_not_finite"
	)
	var ambiguous_nonfinite: Dictionary = GFJsonDocumentReader.parse_text(
		'{"a":0,"a":1,"value":1e309}',
		GFJsonDocumentReader.Root.OBJECT,
		{
			"max_bytes": 128,
			"max_depth": 64,
			"reject_duplicate_members": true,
		}
	)
	assert_eq(
		_option_string(ambiguous_nonfinite, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(ambiguous_nonfinite, "error_code"),
		"number_not_finite"
	)
	assert_eq(
		_option_dictionary(
			GFJsonDocumentReader.parse_text(source, GFJsonDocumentReader.Root.OBJECT),
			"data"
		),
		{ "a": 2.0 }
	)
	var byte_limited: Dictionary = GFJsonDocumentReader.parse_text(
		source,
		GFJsonDocumentReader.Root.OBJECT,
		{
			"max_bytes": 1,
			"max_depth": 64,
			"reject_duplicate_members": true,
		}
	)
	var depth_limited: Dictionary = GFJsonDocumentReader.parse_text(
		source,
		GFJsonDocumentReader.Root.OBJECT,
		{
			"max_bytes": 128,
			"max_depth": 1,
			"reject_duplicate_members": true,
		}
	)
	var malformed: Dictionary = GFJsonDocumentReader.parse_text(
		'{"a":0,"a":}',
		GFJsonDocumentReader.Root.OBJECT,
		{
			"max_bytes": 128,
			"max_depth": 64,
			"reject_duplicate_members": true,
		}
	)
	var array_root: Dictionary = GFJsonDocumentReader.parse_text(
		'[{"a":0,"a":1}]',
		GFJsonDocumentReader.Root.OBJECT,
		{
			"max_bytes": 128,
			"max_depth": 64,
			"reject_duplicate_members": true,
		}
	)
	assert_eq(
		_option_string(byte_limited, "error_kind"),
		"payload_too_large"
	)
	assert_eq(
		_option_string(depth_limited, "error_kind"),
		"nesting_too_deep"
	)
	assert_eq(
		_option_string(malformed, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(array_root, "error_kind"),
		"invalid_root_type"
	)


func test_parse_text_enforces_ascii_and_utf8_byte_boundaries() -> void:
	var ascii_text: String = '{"value":"ascii"}'
	var utf8_text: String = '{"value":"汉字"}'
	var ascii_bytes: int = ascii_text.to_utf8_buffer().size()
	var utf8_bytes: int = utf8_text.to_utf8_buffer().size()
	var ascii_exact: Dictionary = GFJsonDocumentReader.parse_text(
		ascii_text,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": ascii_bytes }
	)
	var ascii_over: Dictionary = GFJsonDocumentReader.parse_text(
		ascii_text,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": ascii_bytes - 1 }
	)
	var utf8_exact: Dictionary = GFJsonDocumentReader.parse_text(
		utf8_text,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": utf8_bytes }
	)
	var utf8_over: Dictionary = GFJsonDocumentReader.parse_text(
		utf8_text,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": utf8_bytes - 1 }
	)

	assert_true(
		_option_bool(ascii_exact, "ok"),
		"ASCII 精确字节边界应通过。"
	)
	assert_eq(
		_option_string(ascii_over, "error_kind"),
		"payload_too_large"
	)
	assert_eq(
		_option_string(ascii_over, "error_code"),
		"byte_limit"
	)
	assert_true(
		_option_bool(utf8_exact, "ok"),
		"多字节 UTF-8 精确字节边界应通过。"
	)
	assert_eq(
		_option_int(utf8_exact, "size_bytes"),
		utf8_bytes
	)
	assert_true(
		utf8_bytes > utf8_text.length(),
		"测试输入必须证明字符数不等于 UTF-8 字节数。"
	)
	assert_eq(
		_option_string(utf8_over, "error_kind"),
		"payload_too_large"
	)


func test_parse_text_enforces_lexical_depth_and_ignores_string_delimiters() -> void:
	var depth_three: String = '{"a":[{"b":true}]}'
	var string_delimiters: String = '{"value":"{[\\\"quoted\\\"]}","slash":"\\\\\\\""}'
	var exact: Dictionary = GFJsonDocumentReader.parse_text(
		depth_three,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": 1048576, "max_depth": 3 }
	)
	var over: Dictionary = GFJsonDocumentReader.parse_text(
		depth_three,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": 1048576, "max_depth": 2 }
	)
	var quoted: Dictionary = GFJsonDocumentReader.parse_text(
		string_delimiters,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": 1048576, "max_depth": 1 }
	)

	assert_true(
		_option_bool(exact, "ok"),
		"根 object 计为第一层，精确深度应通过。"
	)
	assert_eq(
		_option_string(over, "error_kind"),
		"nesting_too_deep"
	)
	assert_true(
		_option_bool(quoted, "ok"),
		"字符串内括号、转义引号和反斜杠不应计入深度。"
	)


func test_parse_text_reports_parse_and_root_type_failures() -> void:
	var malformed: Dictionary = GFJsonDocumentReader.parse_text('{"value":', GFJsonDocumentReader.Root.OBJECT)
	var non_finite_number: Dictionary = GFJsonDocumentReader.parse_text('{"value":1e99999}', GFJsonDocumentReader.Root.OBJECT)
	var underflowing_number: Dictionary = GFJsonDocumentReader.parse_text('{"value":1e-99999}', GFJsonDocumentReader.Root.OBJECT)
	var zero_with_excessive_exponent: Dictionary = GFJsonDocumentReader.parse_text('{"value":0e99999}', GFJsonDocumentReader.Root.OBJECT)
	var finite_large_number: Dictionary = GFJsonDocumentReader.parse_text('{"value":1e308}', GFJsonDocumentReader.Root.OBJECT)
	var parser_non_finite_number: Dictionary = GFJsonDocumentReader.parse_text('{"value":1e309}', GFJsonDocumentReader.Root.OBJECT)
	var long_zero_exponent: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":1e' + "0".repeat(32 * 1024) + '1}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var cancelling_long_mantissa: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":' + "1" + "0".repeat(999) + 'e-700}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var compensated_number_text: String = "0." + "0".repeat(600) + "1e601"
	var compensated_leading_fraction: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":' + compensated_number_text + "}",
		GFJsonDocumentReader.Root.OBJECT
	)
	var negative_compensated_fraction: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":-0.' + "0".repeat(600) + '1E+601}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var compensated_number_string: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":"' + compensated_number_text + '"}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var silently_truncated_fraction: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":0.' + "0".repeat(100) + '1e101}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var silently_underflowed_fraction: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":0.' + "0".repeat(600) + '1}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var extreme_exponent_after_long_mantissa: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":' + "1" + "0".repeat(10_017) + 'e-99999}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var malformed_leading_zero_run: Dictionary = GFJsonDocumentReader.parse_text(
		'{"value":' + "0".repeat(600) + '}',
		GFJsonDocumentReader.Root.OBJECT
	)
	var malformed_embedded_overflow: Dictionary = GFJsonDocumentReader.parse_text('{"value":1-1e99999}', GFJsonDocumentReader.Root.OBJECT)
	var nul_escape_text: String = '{"value":"' + String.chr(92) + 'u0000"}'
	var nul_escape: Dictionary = GFJsonDocumentReader.parse_text(nul_escape_text, GFJsonDocumentReader.Root.OBJECT)
	var escaped_nul_text: String = '{"value":"' + String.chr(92) + String.chr(92) + 'u0000"}'
	var escaped_nul: Dictionary = GFJsonDocumentReader.parse_text(escaped_nul_text, GFJsonDocumentReader.Root.OBJECT)
	var array_root: Dictionary = GFJsonDocumentReader.parse_text("[]", GFJsonDocumentReader.Root.OBJECT)
	var scalar_root: Dictionary = GFJsonDocumentReader.parse_text("7", GFJsonDocumentReader.Root.OBJECT)
	var null_root: Dictionary = GFJsonDocumentReader.parse_text("null", GFJsonDocumentReader.Root.OBJECT)

	assert_eq(
		_option_string(malformed, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(non_finite_number, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(underflowing_number, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_string(zero_with_excessive_exponent, "error_kind"),
		"parse_failed"
	)
	assert_true(
		_option_bool(finite_large_number, "ok"),
		"明确有限的大浮点值不得被词法预检误拒绝。"
	)
	assert_eq(
		_option_string(parser_non_finite_number, "error_kind"),
		"parse_failed",
		"词法上安全但解析为非有限浮点的数值必须在报告返回前拒绝。"
	)
	assert_true(
		_option_bool(long_zero_exponent, "ok"),
		"长零前缀指数应在线性时间内解析。"
	)
	assert_true(
		_option_bool(cancelling_long_mantissa, "ok"),
		"长尾数与负指数相抵消时不得按显式指数误拒绝。"
	)
	assert_true(
		_option_bool(compensated_leading_fraction, "ok"),
		"小数前导零与正指数相抵消时必须按首个有效数字计算数量级。"
	)
	assert_almost_eq(
		_option_float(
			_option_dictionary(compensated_leading_fraction, "data"),
			"value"
		),
		1.0,
		0.000_001,
		"补偿指数后的有限值必须无损解析为 1。"
	)
	assert_eq(
		_option_int(compensated_leading_fraction, "size_bytes"),
		('{"value":' + compensated_number_text + "}").to_utf8_buffer().size(),
		"内部规范化不得改变公开报告中的原始输入字节数。"
	)
	assert_true(_option_bool(negative_compensated_fraction, "ok"))
	assert_almost_eq(
		_option_float(
			_option_dictionary(negative_compensated_fraction, "data"),
			"value"
		),
		-1.0,
		0.000_001,
		"负号、大写 E 和显式正指数必须保留。"
	)
	assert_eq(
		_option_string(
			_option_dictionary(compensated_number_string, "data"),
			"value"
		),
		compensated_number_text,
		"字符串内的数字样文本不得被规范化。"
	)
	assert_true(_option_bool(silently_truncated_fraction, "ok"))
	assert_almost_eq(
		_option_float(
			_option_dictionary(silently_truncated_fraction, "data"),
			"value"
		),
		1.0,
		0.000_001,
		"首个有效数字落在引擎 18 位窗口外时不得静默解析为零。"
	)
	assert_eq(
		_option_string(silently_underflowed_fraction, "error_kind"),
		"parse_failed",
		"规范化后超出安全指数范围的极小值不得回退为静默零。"
	)
	assert_eq(
		_option_string(extreme_exponent_after_long_mantissa, "error_kind"),
		"parse_failed",
		"指数解析的饱和值必须大于绝对字节预算内可抵消的尾数偏移。"
	)
	assert_eq(
		_option_string(malformed_leading_zero_run, "error_kind"),
		"parse_failed",
		"非法长前导零数字必须在 JSON.parse() 前拒绝且不得触发引擎警告。"
	)
	assert_eq(
		_option_string(malformed_embedded_overflow, "error_kind"),
		"parse_failed",
		"畸形数字串中的溢出子串不得绕过纯词法预检。"
	)
	assert_eq(
		_option_string(nul_escape, "error_kind"),
		"parse_failed",
		"解码为 U+0000 的字符串转义必须在 JSON.parse() 前拒绝。"
	)
	assert_true(
		_option_bool(escaped_nul, "ok"),
		"转义后的字面 \\u0000 不应误判为 NUL。"
	)
	assert_eq(
		_option_string(array_root, "error_kind"),
		"invalid_root_type"
	)
	assert_eq(
		_option_string(scalar_root, "error_kind"),
		"invalid_root_type"
	)
	assert_eq(
		_option_string(null_root, "error_kind"),
		"invalid_root_type"
	)
	for report: Dictionary in [
		malformed,
		non_finite_number,
		underflowing_number,
		silently_underflowed_fraction,
		zero_with_excessive_exponent,
		parser_non_finite_number,
		extreme_exponent_after_long_mantissa,
		malformed_leading_zero_run,
		malformed_embedded_overflow,
		nul_escape,
		array_root,
		scalar_root,
		null_root,
	]:
		assert_false(_option_bool(report, "ok"))
		assert_true(
			_option_dictionary(report, "data").is_empty(),
			"失败报告不得保留半解析数据。"
		)
		assert_eq(
			_sorted_string_keys(report),
			REPORT_KEYS
		)


func test_large_byte_override_keeps_the_default_node_depth_and_string_limits() -> void:
	var text: String = "[]" + " ".repeat(1048575)
	var array_root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.ARRAY
	var small: Dictionary = GFJsonDocumentReader.parse_text(text, array_root)
	assert_eq(
		_option_string(small, "error_kind"),
		"payload_too_large"
	)
	var byte_limit: Dictionary = { "max_bytes": 16 * 1024 * 1024 }
	_write_text_fixture(USER_FIXTURE_PATH, text)
	var large: Dictionary = GFJsonDocumentReader.read_file(
		USER_FIXTURE_PATH,
		array_root,
		byte_limit
	)
	assert_true(_option_bool(large, "ok"))
	var imported: Array = large.data
	assert_true(imported.is_empty())
	assert_eq(
		[
			large.max_bytes,
			large.max_nodes,
			large.max_depth,
			large.max_string_chars,
		],
		[
			16777216,
			131072,
			64,
			1048576,
		]
	)
	var many_nodes: String = "[" + "null,".repeat(131071) + "null]"
	assert_eq(
		_parse_error(
			many_nodes,
			array_root,
			byte_limit
		),
		"too_many_nodes"
	)
	var expanded_nodes: Dictionary = GFJsonDocumentReader.parse_text(
		many_nodes,
		array_root,
		{ "max_nodes": 131073 }
	)
	assert_true(_option_bool(expanded_nodes, "ok"))
	assert_eq(
		_option_int(expanded_nodes, "max_bytes"),
		1048576
	)


func test_each_document_declares_its_root_and_rejects_unknown_or_invalid_options() -> void:
	var array_root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.ARRAY
	var object_root: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT
	var either: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.OBJECT_OR_ARRAY
	assert_eq(
		_parse_error("[]", object_root),
		"invalid_root_type"
	)
	assert_eq(
		_parse_error("{}", array_root),
		"invalid_root_type"
	)
	var object_data: Dictionary = GFJsonDocumentReader.parse_text("{}", either).data
	var array_data: Array = GFJsonDocumentReader.parse_text("[]", either).data
	assert_true(object_data.is_empty())
	assert_true(array_data.is_empty())
	for scalar: String in [
		"7",
		"null",
		"true",
		'"x"',
	]:
		assert_eq(
			_parse_error(scalar, either),
			"invalid_root_type"
		)
	for options: Dictionary in [
		{ "max_bytes": 0 },
		{ "max_depth": -1 },
		{ "max_nodes": 1.5 },
		{ "max_string_chars": true },
		{ "profile": 0 },
		{ "profile": 1 },
		{ "max_items": 2 },
	]:
		assert_eq(
			_parse_error(
				"{}",
				object_root,
				options
			),
			"invalid_options"
		)
	var invalid: Dictionary = GFJsonDocumentReader.read_file(
		USER_FIXTURE_PATH,
		object_root,
		{ "max_bytes": 0, "include_content_sha256": true }
	)
	assert_eq(
		_option_string(invalid, "error_kind"),
		"invalid_options"
	)
	assert_true(invalid.has("content_sha256"))
	assert_eq(
		_option_string(
			invalid,
			"content_sha256",
			"<missing or invalid>"
		),
		""
	)
	var depth_65: String = "[".repeat(65) + "0" + "]".repeat(65)
	assert_eq(
		_parse_error(depth_65, array_root),
		"nesting_too_deep"
	)
	var deeper: Dictionary = GFJsonDocumentReader.parse_text(
		depth_65,
		array_root,
		{ "max_depth": 65 }
	)
	assert_true(_option_bool(deeper, "ok"))


func test_document_preflight_counts_keys_containers_values_and_decoded_codepoints() -> void:
	var roots: GFJsonDocumentReader.Root = GFJsonDocumentReader.Root.ARRAY
	var sample: String = '[{"k":"\\ud83c\\udf19"}]'
	var permitted: Dictionary = GFJsonDocumentReader.parse_text(
		sample,
		roots,
		{ "max_nodes": 4, "max_string_chars": 1 }
	)
	assert_true(_option_bool(permitted, "ok"))
	assert_eq(
		_parse_error(
			sample,
			roots,
			{ "max_nodes": 3 }
		),
		"too_many_nodes"
	)
	for source: String in [
		'[{"ab":0}]',
		'["\\u0061\\u0062"]',
		'["月🌙"]',
	]:
		assert_eq(
			_parse_error(
				source,
				roots,
				{ "max_string_chars": 1 }
			),
			"string_too_long"
		)
	for source: String in [
		'["\\ud800"]',
		'["\\udc00"]',
		'["\\u12zz"]',
		'[1,]',
	]:
		assert_eq(
			_parse_error(source, roots),
			"parse_failed"
		)
	var repeated_key_json: String = '[{"k":true,"\\u006b":false}]'
	_write_text_fixture(USER_FIXTURE_PATH, repeated_key_json)
	var result: Dictionary = GFJsonDocumentReader.read_file(
		USER_FIXTURE_PATH,
		roots,
		{ "reject_duplicate_members": true, "include_content_sha256": true }
	)
	assert_eq(
		_option_string(result, "error_kind"),
		"duplicate_member"
	)
	assert_eq(
		_option_string(result, "content_sha256"),
		repeated_key_json.sha256_text()
	)
	assert_true(result.data == null)


func test_read_file_supports_res_and_user_paths_with_exact_size() -> void:
	var text: String = '{"source":"file"}'
	_write_text_fixture(RES_FIXTURE_PATH, text)
	_write_text_fixture(USER_FIXTURE_PATH, text)
	var res_report: Dictionary = GFJsonDocumentReader.read_file(
		RES_FIXTURE_PATH,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": text.to_utf8_buffer().size() }
	)
	var user_report: Dictionary = GFJsonDocumentReader.read_file(
		USER_FIXTURE_PATH.replace("/", "\\"),
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": text.to_utf8_buffer().size() }
	)
	var over_report: Dictionary = GFJsonDocumentReader.read_file(
		USER_FIXTURE_PATH,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": text.to_utf8_buffer().size() - 1 }
	)

	assert_true(
		_option_bool(res_report, "ok"),
		"res:// 文件应能在精确边界读取。"
	)
	assert_true(
		_option_bool(user_report, "ok"),
		"user:// 文件应能从规范化路径读取。"
	)
	assert_eq(
		_option_string(res_report, "source_path"),
		RES_FIXTURE_PATH
	)
	assert_eq(
		_option_string(user_report, "source_path"),
		USER_FIXTURE_PATH
	)
	assert_eq(
		_option_int(user_report, "size_bytes"),
		text.to_utf8_buffer().size()
	)
	assert_eq(
		_option_string(over_report, "error_kind"),
		"payload_too_large"
	)


func test_file_digest_is_bound_to_the_parsed_byte_buffer() -> void:
	var text: String = '{"source":"same-buffer","value":"汉字"}'
	_write_text_fixture(RES_FIXTURE_PATH, text)
	var internal_report: Dictionary = GFJsonDocumentReader.read_file(
		RES_FIXTURE_PATH,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": text.to_utf8_buffer().size(), "include_content_sha256": true }
	)
	var public_report: Dictionary = GFJsonDocumentReader.read_file(
		RES_FIXTURE_PATH,
		GFJsonDocumentReader.Root.OBJECT,
		{ "max_bytes": text.to_utf8_buffer().size() }
	)

	assert_true(_option_bool(internal_report, "ok"))
	assert_eq(
		_sorted_string_keys(internal_report),
		INTERNAL_DIGEST_REPORT_KEYS
	)
	assert_eq(
		_option_string(internal_report, "content_sha256"),
		text.sha256_text(),
		"内部摘要必须来自完成解析的同一份原始 UTF-8 bytes。"
	)
	assert_eq(
		_option_dictionary(internal_report, "data"),
		_option_dictionary(public_report, "data")
	)
	assert_eq(
		_sorted_string_keys(public_report),
		REPORT_KEYS,
		"新增内部入口不得扩大公开报告 schema。"
	)


func test_read_file_reports_missing_and_invalid_utf8_inputs() -> void:
	var missing: Dictionary = GFJsonDocumentReader.read_file(USER_FIXTURE_PATH, GFJsonDocumentReader.Root.OBJECT)

	assert_eq(
		_option_string(missing, "error_kind"),
		"open_failed"
	)
	assert_eq(
		_option_string(missing, "error_code"),
		"file_open_failed"
	)
	assert_string_contains(
		_option_string(missing, "error"),
		USER_FIXTURE_PATH
	)
	assert_eq(
		_option_string(missing, "source_path"),
		USER_FIXTURE_PATH
	)
	var invalid_sequences: Array[PackedByteArray] = [
		PackedByteArray([0x80]),
		PackedByteArray([0xc0, 0xaf]),
		PackedByteArray(
			[
				0xed,
				0xa0,
				0x80,
			]
		),
		PackedByteArray(
			[
				0xf4,
				0x90,
				0x80,
				0x80,
			]
		),
		PackedByteArray([0xe2, 0x82]),
	]
	for invalid_sequence: PackedByteArray in invalid_sequences:
		_write_bytes_fixture(USER_FIXTURE_PATH, invalid_sequence)
		var invalid_utf8: Dictionary = GFJsonDocumentReader.read_file(USER_FIXTURE_PATH, GFJsonDocumentReader.Root.OBJECT)
		assert_eq(
			_option_string(invalid_utf8, "error_kind"),
			"read_failed"
		)
		assert_eq(
			_option_int(invalid_utf8, "size_bytes"),
			invalid_sequence.size()
		)
		assert_eq(
			_option_string(invalid_utf8, "error_code"),
			"utf8_invalid"
		)
		assert_true(_option_dictionary(invalid_utf8, "data").is_empty())

	var nul_truncated_bytes: PackedByteArray = PackedByteArray(
		[
			0x7b,
			0x7d,
			0x00,
			0x5b,
			0x5d,
		]
	)
	_write_bytes_fixture(USER_FIXTURE_PATH, nul_truncated_bytes)
	var nul_report: Dictionary = GFJsonDocumentReader.read_file(USER_FIXTURE_PATH, GFJsonDocumentReader.Root.OBJECT)
	assert_eq(
		_option_string(nul_report, "error_kind"),
		"parse_failed"
	)
	assert_eq(
		_option_int(nul_report, "size_bytes"),
		nul_truncated_bytes.size()
	)
	assert_eq(
		_option_string(nul_report, "error_code"),
		"raw_nul_byte"
	)
	assert_true(_option_dictionary(nul_report, "data").is_empty())


func test_extension_discovery_accounts_for_each_read() -> void:
	var text: String = '{"adapter":true}'
	_write_text_fixture(USER_FIXTURE_PATH, text)
	var extension_budget: Dictionary = EXTENSION_READER.make_budget_state({ "max_json_total_bytes": text.to_utf8_buffer().size(), })
	var extension_success: Dictionary = EXTENSION_READER.read_object_report(
		USER_FIXTURE_PATH,
		{},
		extension_budget
	)
	var extension_exhausted: Dictionary = EXTENSION_READER.read_object_report(
		USER_FIXTURE_PATH,
		{},
		extension_budget
	)
	var nested_text: String = '{"outer":{"inner":true}}'
	_write_text_fixture(USER_FIXTURE_PATH, nested_text)
	var extension_depth_budget: Dictionary = EXTENSION_READER.make_budget_state({ "max_json_total_bytes": nested_text.to_utf8_buffer().size(), "max_json_depth": 1, })
	var extension_depth_failure: Dictionary = EXTENSION_READER.read_object_report(
		USER_FIXTURE_PATH,
		{},
		extension_depth_budget
	)
	var wide: String = '{"values":[' + "0,".repeat(131072) + "0]}"
	_write_text_fixture(USER_FIXTURE_PATH, wide)
	var node_budget: Dictionary = EXTENSION_READER.make_budget_state()
	var node_failure: Dictionary = EXTENSION_READER.read_object_report(
		USER_FIXTURE_PATH,
		{},
		node_budget
	)
	assert_false(
		_option_bool(
			node_failure,
			"ok",
			true
		)
	)
	assert_true(_option_bool(node_failure, "budget_exceeded"))
	assert_true(_option_bool(node_budget, "budget_exceeded"))

	assert_true(
		_option_bool(extension_success, "ok"),
		"预算内 extension adapter 应成功。"
	)
	assert_eq(
		_sorted_string_keys(extension_success),
		[
			"budget_exceeded",
			"data",
			"errors",
			"ok",
			"size_bytes",
			"source_path",
		],
		"kernel/extension adapter 必须保留既有六字段报告。"
	)
	assert_eq(
		_option_int(extension_budget, "consumed_bytes"),
		text.to_utf8_buffer().size(),
		"extension 累计预算必须按公共 reader 观测到的同一份字节结算。"
	)
	assert_false(
		_option_bool(extension_exhausted, "ok"),
		"累计预算耗尽后不得再次读取。"
	)
	assert_true(_option_bool(extension_exhausted, "budget_exceeded"))
	assert_eq(
		_option_int(extension_exhausted, "size_bytes"),
		0,
		"累计预算已耗尽时必须在读取和 JSON.parse 前失败。"
	)
	assert_true(
		_option_string_array(extension_exhausted, "errors").any(
			func(message: String) -> bool:
				return message.contains("max_json_total_bytes"),
		),
		"耗尽分支必须保留稳定累计预算诊断。"
	)
	assert_false(_option_bool(extension_depth_failure, "ok"))
	assert_true(
		_option_bool(extension_depth_failure, "budget_exceeded"),
		"extension adapter 的词法深度超限必须持久传播共享预算状态。"
	)


# --- 私有/辅助方法 ---

func _write_text_fixture(path: String, text: String) -> void:
	_write_bytes_fixture(
		path,
		text.to_utf8_buffer()
	)


func _write_bytes_fixture(path: String, bytes: PackedByteArray) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(
		file,
		"测试 fixture 必须可写：%s" % path
	)
	if file == null:
		return
	var stored: bool = file.store_buffer(bytes)
	var write_error: Error = file.get_error()
	file.close()
	assert_true(stored, "测试 fixture 的全部 bytes 必须完成写入。")
	assert_eq(
		write_error,
		OK,
		"测试 fixture 写入必须成功。"
	)


func _remove_fixture(path: String) -> void:
	var absolute_path: String = ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		var remove_error: Error = DirAccess.remove_absolute(absolute_path)
		assert_eq(
			remove_error,
			OK,
			"测试 fixture 清理必须成功：%s" % path
		)


func _sorted_string_keys(dictionary: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for raw_key: Variant in dictionary.keys():
		assert_true(
			raw_key is String,
			"JSON-safe report key 必须是 String。"
		)
		if raw_key is String:
			var key: String = raw_key
			result.append(key)
	result.sort()
	return result


func _parse_error(
	text: String,
	roots: GFJsonDocumentReader.Root,
	options: Dictionary = {}
) -> String:
	var report: Dictionary = GFJsonDocumentReader.parse_text(
		text,
		roots,
		options
	)
	return _option_string(report, "error_kind")


func _option_bool(
	options: Dictionary,
	key: String,
	default_value: bool = false
) -> bool:
	if options.has(key) and options[key] is bool:
		var value: bool = options[key]
		return value
	return default_value


func _option_int(
	options: Dictionary,
	key: String,
	default_value: int = 0
) -> int:
	if options.has(key) and options[key] is int:
		var value: int = options[key]
		return value
	return default_value


func _option_float(
	options: Dictionary,
	key: String,
	default_value: float = 0.0
) -> float:
	if options.has(key) and options[key] is float:
		var value: float = options[key]
		return value
	if options.has(key) and options[key] is int:
		var integer_value: int = options[key]
		return float(integer_value)
	return default_value


func _option_string(
	options: Dictionary,
	key: String,
	default_value: String = ""
) -> String:
	if options.has(key) and options[key] is String:
		var value: String = options[key]
		return value
	return default_value


func _option_dictionary(options: Dictionary, key: String) -> Dictionary:
	if options.has(key) and options[key] is Dictionary:
		var value: Dictionary = options[key]
		return value
	return {}


func _option_string_array(options: Dictionary, key: String) -> Array[String]:
	var result: Array[String] = []
	if not options.has(key) or not options[key] is Array:
		return result
	var values: Array = options[key]
	for raw_value: Variant in values:
		if raw_value is String:
			var value: String = raw_value
			result.append(value)
	return result


func test_public_syntax_errors_are_independent_of_integer_mode_and_entry_point() -> void:
	for source: String in [
		'{"a":}',
		'{"a" 1}',
		'[1 2]',
		'[1,]',
		'{"a":01}',
	]:
		_write_text_fixture(USER_FIXTURE_PATH, source)
		for exact: bool in [false, true]:
			var options: Dictionary = { "exact_integers": exact }
			var parsed: Dictionary = GFJsonDocumentReader.parse_text(
				source,
				GFJsonDocumentReader.Root.OBJECT_OR_ARRAY,
				options
			)
			var loaded: Dictionary = GFJsonDocumentReader.read_file(
				USER_FIXTURE_PATH,
				GFJsonDocumentReader.Root.OBJECT_OR_ARRAY,
				options
			)
			for report: Dictionary in [parsed, loaded]:
				assert_false(
					GFVariantData.get_option_bool(report, "ok"),
					source
				)
				assert_eq(
					GFVariantData.get_option_string(report, "error_kind"),
					"parse_failed",
					source
				)
				assert_false(GFVariantData.get_option_string(report, "error").is_empty())
				if exact and source == '{"a":}':
					assert_eq(
						GFVariantData.get_option_string(report, "pointer"),
						"/a"
					)
					assert_false(GFVariantData.get_option_dictionary(report, "span").is_empty())


func test_exact_integer_lexemes_and_overflow_location() -> void:
	var options: Dictionary = { "exact_integers": true, "reject_duplicate_members": true }
	var reader: Dictionary = GFJsonDocumentReader.parse_text(
		"[2,2.0,2e0,9007199254740992,9007199254740993,-9223372036854775808,9223372036854775807]",
		GFJsonDocumentReader.Root.ARRAY,
		options
	)
	var accepted: bool = reader.ok
	assert_true(accepted)
	assert_eq(
		typeof(reader.data[0]),
		TYPE_INT
	)
	assert_eq(
		typeof(reader.data[1]),
		TYPE_FLOAT
	)
	assert_eq(
		typeof(reader.data[2]),
		TYPE_FLOAT
	)
	var large: int = reader.data[3]
	var large_next: int = reader.data[4]
	assert_eq(
		large_next - large,
		1
	)
	assert_eq(
		str(reader.data[5]),
		"-9223372036854775808"
	)
	assert_eq(
		str(reader.data[6]),
		"9223372036854775807"
	)
	for literal: String in ["9223372036854775808", "-9223372036854775809"]:
		var failure: Dictionary = GFJsonDocumentReader.parse_text(
			'{"nested":[' + literal + ']}',
			GFJsonDocumentReader.Root.OBJECT,
			options
		)
		var accepted_overflow: bool = failure.ok
		assert_false(accepted_overflow)
		assert_true(failure.has("data") and failure.data == null)
		assert_eq(
			str(failure.error_kind),
			"number_out_of_range"
		)
		assert_eq(
			str(failure.pointer),
			"/nested/0"
		)


func test_exact_integer_overflow_reports_the_full_token_span_at_any_length() -> void:
	for digits: int in [
		20,
		308,
		309,
		600,
	]:
		for sign_text: String in ["", "-"]:
			var token: String = sign_text + "9".repeat(digits)
			var source: String = '{"nested":[' + token + ']}'
			_write_text_fixture(USER_FIXTURE_PATH, source)
			var options: Dictionary = { "exact_integers": true }
			var parsed: Dictionary = GFJsonDocumentReader.parse_text(
				source,
				GFJsonDocumentReader.Root.OBJECT,
				options
			)
			var loaded: Dictionary = GFJsonDocumentReader.read_file(
				USER_FIXTURE_PATH,
				GFJsonDocumentReader.Root.OBJECT,
				options
			)
			for report: Dictionary in [parsed, loaded]:
				assert_eq(
					GFVariantData.get_option_string(report, "error_kind"),
					"number_out_of_range"
				)
				assert_eq(
					GFVariantData.get_option_string(report, "pointer"),
					"/nested/0"
				)
				var span: Dictionary = GFVariantData.get_option_dictionary(report, "span")
				assert_eq(
					GFVariantData.get_option_int(span, "column"),
					source.find(token) + 1
				)
				assert_eq(
					GFVariantData.get_option_int(span, "length"),
					token.length()
				)


func test_exact_integers_keeps_the_ordinary_document_float_domain() -> void:
	for literal: String in [
		"1e-308",
		"-1e-308",
		"1.25e-16",
		"3e25",
		"1.5",
	]:
		var text: String = "[" + literal + "]"
		var ordinary: Dictionary = GFJsonDocumentReader.parse_text(text, GFJsonDocumentReader.Root.ARRAY)
		var exact: Dictionary = GFJsonDocumentReader.parse_text(
			text,
			GFJsonDocumentReader.Root.ARRAY,
			{ "exact_integers": true }
		)
		assert_true(GFVariantData.get_option_bool(ordinary, "ok"))
		assert_true(GFVariantData.get_option_bool(exact, "ok"))
		if ordinary.ok and exact.ok:
			var expected: float = ordinary.data[0]
			var value: float = exact.data[0]
			assert_true(is_finite(value) and value != 0.0)
			assert_eq(value, expected)


func test_exact_document_uses_explicit_frames_for_mixed_containers() -> void:
	var opens: PackedStringArray = []
	var closes: PackedStringArray = []
	for index: int in 600:
		var _added: bool = opens.append("[" if index % 2 == 0 else "{\"k\":")
		var _closed: bool = closes.append("]" if index % 2 == 0 else "}")
	closes.reverse()
	var text: String = "".join(opens) + "9007199254740993" + "".join(closes)
	var options: Dictionary = {
		"exact_integers": true,
		"max_depth": 600,
		"reject_duplicate_members": true,
	}
	var report: Dictionary = GFJsonDocumentReader.parse_text(
		text,
		GFJsonDocumentReader.Root.ARRAY,
		options
	)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	var leaf: Variant = report.get("data")
	if GFVariantData.get_option_bool(report, "ok"):
		for index: int in 600:
			leaf = leaf[0] if index % 2 == 0 else leaf["k"]
		assert_true(leaf is int)
		if leaf is int:
			var integer: int = leaf
			assert_eq(integer, 9007199254740993)
	options["max_depth"] = 599
	var limited: Dictionary = GFJsonDocumentReader.parse_text(
		text,
		GFJsonDocumentReader.Root.ARRAY,
		options
	)
	assert_eq(
		GFVariantData.get_option_string(limited, "error_kind"),
		"nesting_too_deep"
	)
