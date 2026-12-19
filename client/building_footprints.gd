extends RefCounted
## Read-only normalized projection of native placements; legacy camp flags do not
## reserve any additional tiles. Each placement is shared by its covered cells.
const KINDS := ["settlement", "warehouse", "workshop", "residence"]

static func collect(tribes: Array, dimensions: Vector2i) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var world_rect := Rect2i(Vector2i.ZERO, dimensions)
	for tribe: Dictionary in tribes:
		var economy: Dictionary = tribe.get("economy", {})
		for item: Dictionary in economy.get("placed", []):
			var kind := str(item.get("building", ""))
			var anchor := Vector2i(int(item.get("x", -1)), int(item.get("y", -1)))
			var extent := Vector2i(int(item.get("width", 0)), int(item.get("height", 0)))
			var bounds := Rect2i(anchor, extent)
			if kind in KINDS and extent.x > 0 and extent.y > 0 and extent.x <= 4 and extent.y <= 4 and world_rect.encloses(bounds):
				rows.append({"kind": kind, "rect": bounds, "tribe_id": int(tribe.id), "elevation": int(item.get("elevation", 0))})
	return rows

static func index(placements: Array[Dictionary]) -> Dictionary:
	var by_cell: Dictionary = {}
	for item: Dictionary in placements:
		var rect: Rect2i = item.rect
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				by_cell[Vector2i(x, y)] = item
	return by_cell
