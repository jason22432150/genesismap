extends RefCounted
## Read-only display of the native ecological phase, portion limit and next change.
const STRIDE := 5
enum Kind { NONE, TREE, FRUIT, WILDLIFE, STONE }
enum Phase { GROWING, AVAILABLE, RECOVERING, SPENT }

static func describe(data: PackedInt32Array, chinese: bool) -> String:
	if data.size() != STRIDE or data[0] <= Kind.NONE or data[0] > Kind.STONE:
		return ""
	var names := ["", "自然樹木", "野果", "野生動物棲地", "地表石材"] if chinese else ["", "Tree", "Wild fruit", "Wildlife habitat", "Surface stone"]
	var title: String = names[data[0]]
	match data[1]:
		Phase.AVAILABLE:
			var prefix := "%s：剩 %d／%d 份" if chinese else "%s: %d/%d portions"
			return prefix % [title, data[2], data[3]]
		Phase.GROWING:
			return ("%s：生長中（%d 步）" if chinese else "%s: growing (%d ticks)") % [title, data[4]]
		Phase.RECOVERING:
			return ("%s：恢復中（%d 步）" if chinese else "%s: recovering (%d ticks)") % [title, data[4]]
		Phase.SPENT:
			return ("%s：已採盡，不再生" if chinese else "%s: depleted; no regrowth") % title
	return ""

static func mesh_name(kind: int, phase: int, available: int) -> String:
	match kind:
		Kind.TREE:
			return "stump" if phase == Phase.RECOVERING else ("sapling" if phase == Phase.GROWING else "tree")
		Kind.FRUIT:
			return "fruit" if phase == Phase.AVAILABLE and available > 0 else "fruit_bare"
		Kind.WILDLIFE:
			return "wildlife" if phase == Phase.AVAILABLE and available > 0 else ""
		Kind.STONE:
			return "stone" if phase == Phase.AVAILABLE and available > 0 else ""
	return ""
