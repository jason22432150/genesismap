extends SceneTree
var failures:Array[String]=[]
func _initialize():run.call_deferred()
func check(ok:bool,why:String):
	if not ok:failures.append(why)
func status(w:Object)->Dictionary:return JSON.parse_string(w.ai_status_json())
func fixture(endpoint:String, tag:String, preset:int, count:int)->Object:
	var w=ClassDB.instantiate("GenesisWorld")
	check(w.set_player_mode(2) and w.begin_civilization_demo(),"civilization fixture")
	check(w.set_ai_performance_preset(preset).is_empty(),"preset setter")
	var thinking:Dictionary=JSON.parse_string(w.ai_thinking_settings_json())
	thinking.mode="fast"
	check(w.set_ai_thinking_settings_json(JSON.stringify(load("res://ai_thinking_preferences.gd").wire(thinking))).is_empty(),"independent fixed Fast thinking policy")
	check(w.set_ai_profile_with_options("fixture",endpoint,tag,false,false,true).is_empty(),"profile fixture")
	check(int(status(w).profiles[0].backend_capacity)==1 and status(w).profiles[0].capacity_status=="unverified","unknown provider must default to one slot")
	check(w.begin_ai_capacity_probe("fixture").is_empty(),"explicit fixture slot probe")
	var probe_deadline:=Time.get_ticks_msec()+5000
	var probe:Dictionary={}
	while Time.get_ticks_msec()<probe_deadline:
		probe=JSON.parse_string(w.poll_ai_capacity_probe())
		if probe.get("state")!="pending":break
		await create_timer(0.01).timeout
	check(probe.get("state")=="ok" and int(probe.get("slots",0))==4 and int(status(w).profiles[0].backend_capacity)==4,"verified four physical service slots")
	check(int(status(w).profiles[0].requests)==0,"capacity probe dispatched inference")
	var snapshot:Dictionary=JSON.parse_string(w.snapshot_json())
	var actors:Array=[]
	for t in snapshot.tribes:actors.append([0,int(t.id)])
	for side in snapshot.tribes:
		for r in snapshot.entities:
			if r.get("tribe_id")==side.id:
				actors.append([1,int(r.id)]);break
	check(actors.size()>=count,"actual actors available")
	for i in range(count):
		check(w.configure_ai_agent(actors[i][0],actors[i][1],"fixture",60,1).is_empty(),"native assignment")
		check(w.trigger_ai_agent(actors[i][0],actors[i][1]).is_empty(),"explicit manual request")
	return w
func drain(w:Object,count:int,cap:int,shrink:=false):
	var deadline:=Time.get_ticks_msec()+8000
	var peak:=0
	var prior:=int(status(w).performance.physical_workers)
	while Time.get_ticks_msec()<deadline:
		var st:Dictionary=status(w)
		var n:=int(st.performance.physical_workers)
		peak=maxi(peak,n)
		check((n<=cap) or (shrink and n<=prior),"physical concurrency over selected cap")
		if int(st.profiles[0].requests)==count and n==0:break
		prior=n
		check(w.advance_ticks(1)==1,"world stalled waiting for model")
		await create_timer(0.025).timeout
	var final:Dictionary=status(w)
	check(int(final.profiles[0].requests)==count and int(final.performance.physical_workers)==0,"request count or worker drain incomplete")
	return peak
func run():
	var args:=OS.get_cmdline_user_args()
	if args.size()!=1:push_error("PERFORMANCE_WIRE_FAIL missing loopback port");quit(1);return
	var endpoint:="http://127.0.0.1:%s/v1/chat/completions"%args[0]
	for preset in range(3):
		var expected:int=[1,2,4][preset]
		var w=await fixture(endpoint,["fixture-low","fixture-balanced","fixture-high"][preset],preset,6)
		check(w.advance_ticks(1)==1,"first tick failed")
		check(int(status(w).performance.physical_workers)==expected,"first dispatch cap incorrect")
		var peak:int=await drain(w,6,expected)
		print("PERFORMANCE_WIRE preset=",preset," cap=",expected," peak_reserved=",peak)
	var switched=await fixture(endpoint,"fixture-switch",2,6)
	check(switched.advance_ticks(1)==1 and int(status(switched).performance.physical_workers)==4,"high initial four reservations")
	var old:Dictionary=status(switched)
	check(switched.set_ai_performance_preset(0).is_empty(),"downshift rejected")
	var after:Dictionary=status(switched)
	check(after.performance.draining and int(after.performance.physical_workers)==4 and after.limited_attempts==old.limited_attempts,"downshift incorrectly dropped reservations or budget")
	await drain(switched,6,1,true)
	print("PERFORMANCE_WIRE_DRAIN_OK")
	var down=await fixture(endpoint,"fixture-down",0,1)
	check(down.advance_ticks(1)==1,"failed-provider tick")
	await drain(down,1,1)
	var tick_before:int=JSON.parse_string(down.snapshot_json()).tick
	check(down.advance_ticks(100)==100,"world stopped after provider error")
	var tick_after:int=JSON.parse_string(down.snapshot_json()).tick
	check(tick_after==tick_before+100,"native world lost time after provider error")
	var report:Dictionary=status(down)
	check(int(report.profiles[0].transport_errors)>0,"fixture error not observed")
	check(report.reports.any(func(row):return row.outcome in ["fallback","paused"]),"no real fallback report")
	for why in failures:push_error("PERFORMANCE_WIRE_FAIL "+why)
	if failures.is_empty():print("GENESIS_PERFORMANCE_WIRE_OK")
	quit(0 if failures.is_empty() else 1)
