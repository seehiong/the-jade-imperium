extends PanelContainer
class_name HUDFrame
## Lacquer/parchment panel with a double gold rim and corner diamond studs.

enum Kind { LACQUER, PARCHMENT, JADE }

var kind: Kind = Kind.LACQUER
var studs: bool = true
var inner_rim: bool = true


static func create(p_kind: Kind = Kind.LACQUER, pad: Vector4 = Vector4(12, 8, 12, 8)) -> HUDFrame:
	var f := HUDFrame.new()
	f.kind = p_kind
	var sb: StyleBoxFlat
	match p_kind:
		Kind.PARCHMENT:
			sb = HUDStyle.parchment_panel()
		Kind.JADE:
			sb = HUDStyle.panel(HUDStyle.LACQUER, HUDStyle.GOLD, 2, 3)
		_:
			sb = HUDStyle.panel()
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	f.add_theme_stylebox_override("panel", sb)
	f.mouse_filter = Control.MOUSE_FILTER_STOP
	return f


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	if inner_rim:
		var rim_col := HUDStyle.PARCHMENT_EDGE if kind == Kind.PARCHMENT else HUDStyle.GOLD_DIM
		rim_col.a = 0.75
		draw_rect(r.grow(-5.0), rim_col, false, 1.0)
	if studs:
		var c := HUDStyle.GOLD_BRIGHT if kind != Kind.PARCHMENT else HUDStyle.PARCHMENT_EDGE
		for p in [Vector2(0, 0), Vector2(size.x, 0), Vector2(0, size.y), size]:
			_diamond(p, 5.0, c)
		if kind == Kind.JADE:
			for p in [Vector2(size.x * 0.5, 0), Vector2(size.x * 0.5, size.y), Vector2(0, size.y * 0.5), Vector2(size.x, size.y * 0.5)]:
				_diamond(p, 4.0, HUDStyle.JADE)


func _diamond(c: Vector2, s: float, col: Color) -> void:
	var pts := PackedVector2Array([c + Vector2(0, -s), c + Vector2(s, 0), c + Vector2(0, s), c + Vector2(-s, 0)])
	draw_colored_polygon(pts, HUDStyle.LACQUER_LO)
	var inner := PackedVector2Array([c + Vector2(0, -s + 1.5), c + Vector2(s - 1.5, 0), c + Vector2(0, s - 1.5), c + Vector2(-s + 1.5, 0)])
	draw_colored_polygon(inner, col)
