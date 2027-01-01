extends RefCounted
## Local non-secret settings only. Profile/actor grants and capabilities never persist.
const MODES := ["auto","fast","balanced","deep"]
const PRESETS := ["fast","balanced","deep"]
static func defaults() -> Dictionary:
	return {"mode":"auto","presets":{
		"fast":{"max_tokens":128,"timeout_ms":12000,"temperature_milli":0,"history_limit":2,"thinking":false,"reasoning_budget_tokens":0},
		"balanced":{"max_tokens":256,"timeout_ms":20000,"temperature_milli":0,"history_limit":4,"thinking":false,"reasoning_budget_tokens":0},
		"deep":{"max_tokens":512,"timeout_ms":45000,"temperature_milli":100,"history_limit":8,"thinking":true,"reasoning_budget_tokens":256}}}
static func _integer(value: Variant, lo: int, hi: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)==floor(float(value)) and value>=lo and value<=hi
static func normalize(value: Variant) -> Dictionary:
	if not value is Dictionary or value.get("mode") not in MODES or not value.get("presets") is Dictionary: return {}
	var entries:Dictionary=value.presets
	if entries.size()!=3: return {}
	var result:Dictionary={"mode":value.mode,"presets":{}}
	for preset:String in PRESETS:
		var row:Variant=entries.get(preset)
		if not row is Dictionary or row.size()!=6 or not _integer(row.get("max_tokens"),64,512) or not _integer(row.get("timeout_ms"),5000,45000) or not _integer(row.get("temperature_milli"),0,700) or not _integer(row.get("history_limit"),0,8) or not row.get("thinking") is bool or not _integer(row.get("reasoning_budget_tokens"),0,maxi(0,int(row.max_tokens)-128)): return {}
		result.presets[preset]={"max_tokens":int(row.max_tokens),"timeout_ms":int(row.timeout_ms),"temperature_milli":int(row.temperature_milli),"history_limit":int(row.history_limit),"thinking":row.thinking,"reasoning_budget_tokens":int(row.reasoning_budget_tokens)}
	return result

# Godot parses JSON numbers as floats. Normalize the wire to integer fields
# expected by native serde, without persisting any session overrides.
static func wire(value: Dictionary) -> Dictionary:
	var result:=normalize(value)
	if result.is_empty():return {}
	var profiles:Variant=value.get("profile_overrides",{})
	var agents:Variant=value.get("agent_overrides",[])
	if not profiles is Dictionary or not agents is Array:return {}
	result.profile_overrides={}
	result.agent_overrides=[]
	for alias:Variant in profiles:
		if not alias is String or profiles[alias] not in MODES:return {}
		result.profile_overrides[alias]=profiles[alias]
	for row:Variant in agents:
		if not row is Dictionary or row.get("kind") not in ["tribe","resident"] or row.get("mode") not in MODES or not _integer(row.get("id"),1,9007199254740991):return {}
		result.agent_overrides.append({"kind":row.kind,"id":int(row.id),"mode":row.mode})
	return result
