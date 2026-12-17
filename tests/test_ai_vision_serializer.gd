extends AutoworkTest


func _make_solid_image(w: int, h: int, color: Color) -> Image:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img


func test_capture_image_resize_grayscale_and_roi() -> void:
	var vis := AIVisionSerializer.new()
	var src := _make_solid_image(32, 16, Color(0.8, 0.2, 0.1, 1.0))

	var resized := vis.capture_image(src, 8, 4, true)
	assert_not_null(resized)
	assert_eq(resized.get_width(), 8)
	assert_eq(resized.get_height(), 4)
	assert_eq(resized.get_format(), Image.FORMAT_L8)
	assert_eq(src.get_width(), 32, "Source image must not be mutated")
	assert_eq(src.get_format(), Image.FORMAT_RGBA8, "Source image format must not be mutated")

	var cropped := vis.capture_image(src, 0, 0, false, Rect2i(4, 2, 12, 10))
	assert_not_null(cropped)
	assert_eq(cropped.get_width(), 12)
	assert_eq(cropped.get_height(), 10)


func test_image_to_float_tensor_ascii_and_base64_png() -> void:
	var vis := AIVisionSerializer.new()
	var white := _make_solid_image(8, 8, Color(1.0, 1.0, 1.0, 1.0))
	var black := _make_solid_image(8, 8, Color(0.0, 0.0, 0.0, 1.0))

	var norm_tensor := vis.image_to_float_tensor(white, true)
	assert_eq(norm_tensor.size(), 64)
	assert_gt(norm_tensor[0], 0.99)

	var raw_tensor := vis.image_to_float_tensor(white, false)
	assert_eq(raw_tensor.size(), 64)
	assert_gt(raw_tensor[0], 254.0)

	var ascii := vis.image_to_ascii(white, 10, 4)
	var rows := ascii.split("\n")
	assert_eq(rows.size(), 4)
	assert_eq(rows[0].length(), 10)
	assert_string_contains(rows[0], "@")

	var dark_ascii := vis.image_to_ascii(black, 6, 3)
	assert_eq(dark_ascii.split("\n").size(), 3)

	var b64 := vis.image_to_base64_png(white)
	assert_false(b64.is_empty())
	var raw_png := Marshalls.base64_to_raw(b64)
	var decoded := Image.new()
	assert_eq(decoded.load_png_from_buffer(raw_png), OK)
	assert_eq(decoded.get_width(), 8)
	assert_eq(decoded.get_height(), 8)


func test_frame_delta_and_keyframe_gating() -> void:
	var vis := AIVisionSerializer.new()
	var black := _make_solid_image(16, 16, Color(0.0, 0.0, 0.0, 1.0))
	var white := _make_solid_image(16, 16, Color(1.0, 1.0, 1.0, 1.0))

	assert_almost_eq(vis.compute_frame_delta(black, black), 0.0, 0.001)
	assert_gt(vis.compute_frame_delta(black, white), 0.95)
	assert_almost_eq(vis.compute_frame_delta(null, white), 1.0, 0.001)

	vis.reset_last_frame()
	assert_true(vis.should_update_frame(black, 0.02), "First frame after reset should be accepted")
	assert_false(vis.should_update_frame(black, 0.02), "Identical frame should be gated")
	assert_true(vis.should_update_frame(white, 0.02), "High-delta frame should be accepted")


func test_state_diff_markdown_and_adapters() -> void:
	var vis := AIVisionSerializer.new()
	var prev := {"hp": 100, "gold": 50, "pos": {"x": 1, "y": 2}}
	var curr := {"hp": 80, "mana": 25, "pos": {"x": 3, "y": 2}}

	var diff := vis.diff_state(prev, curr)
	assert_has(diff["added"], "mana")
	assert_has(diff["changed"], "hp")
	assert_has(diff["changed"], "pos/x")
	assert_does_not_have(diff["changed"], "pos/y")
	assert_has(diff["removed"], "gold")

	var md := vis.serialize_dict_to_markdown({"zeta": 2, "alpha": 1}, "Snapshot")
	assert_string_starts_with(md, "## Snapshot")
	assert_lt(md.find("alpha"), md.find("zeta"), "Markdown keys should be sorted deterministically")

	assert_eq(vis.get_adapter_names().size(), 0)
	vis.register_adapter("weather", func() -> Dictionary: return {"sky": "clear"})
	vis.register_adapter("audio", func() -> String: return "quiet")
	assert_true(vis.has_adapter("weather"))
	assert_eq(vis.get_adapter_names(), PackedStringArray(["audio", "weather"]))

	var ctx := vis.build_state_context({"level": 3})
	assert_string_contains(ctx, "clear")
	assert_string_contains(ctx, "quiet")
	assert_string_contains(ctx, "level")

	vis.unregister_adapter("weather")
	assert_false(vis.has_adapter("weather"))
	vis.clear_adapters()
	assert_eq(vis.get_adapter_names().size(), 0)


func test_serialize_node_state() -> void:
	var vis := AIVisionSerializer.new()
	var root := Node2D.new()
	root.name = "HeroRoot"
	root.position = Vector2(12, 34)
	root.add_to_group("players")

	var lbl := Label.new()
	lbl.name = "StatusLabel"
	lbl.text = "Ready"
	root.add_child(lbl)
	add_child_autofree(root)

	var snapshot := vis.serialize_node_state(root, 2)
	assert_eq(snapshot["name"], "HeroRoot")
	assert_eq(snapshot["class"], "Node2D")
	assert_has(snapshot, "children")
	var children: Array = snapshot["children"]
	assert_eq(children.size(), 1)
	assert_eq(children[0]["name"], "StatusLabel")
	assert_eq(children[0]["text"], "Ready")
