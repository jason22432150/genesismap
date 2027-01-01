extends RefCounted
## Local scheduling only; one native Tick remains one native Tick.
# Stable logical IDs preserve legacy indices 0..6; UI ordering is separate.
const RATES := [1.0,2.0,4.0,8.0,0.25,0.5,0.25,0.0625,0.125]
const IDS := ["normal","double","quadruple","eightfold","quarter","half","auto","sixteenth","eighth"]
const AUTO := 6
const DISPLAY_ORDER := [7,8,4,5,0,1,2,3,AUTO]
const DISPLAY_MULTIPLIER := 4.0
const MIN_PHYSICAL_RATE := 0.0625
const RECOVERY_MS := 2000
var selection := AUTO
var current_level := 0
var observed_level := 0
var _quiet_since := -1
var _last_ms := -1

static func index_for(value:Variant)->int:
	return IDS.find(value) if value is String and value in IDS else AUTO
static func ceiling(index:int)->float:
	return RATES[index] if index in range(RATES.size()) else RATES[AUTO]

func reset()->void:
	current_level=0
	observed_level=0
	_quiet_since=-1
	_last_ms=-1

func choose(index:int,level:int=0)->void:
	if index<0 or index>=RATES.size():return
	selection=index
	reset()
	if selection==AUTO:
		current_level=clampi(level,0,2)
		observed_level=current_level

func rate()->float:
	return [0.25,0.125,0.0625][current_level] if selection==AUTO else RATES[selection]
func batch()->int:
	return maxi(1,int(rate()))
func interval(base:float)->float:
	return base/minf(1.0,rate())

func observe(level:int,now_ms:int)->void:
	if selection!=AUTO:return
	observed_level=clampi(level,0,2)
	if _last_ms>=0 and now_ms<_last_ms:
		_quiet_since=-1
	_last_ms=now_ms
	if observed_level>=current_level:
		current_level=observed_level
		_quiet_since=-1
	elif _quiet_since<0:
		_quiet_since=now_ms
	elif now_ms-_quiet_since>=RECOVERY_MS:
		current_level=observed_level
		_quiet_since=-1

func recovering()->bool:
	return selection==AUTO and observed_level<current_level and _quiet_since>=0
