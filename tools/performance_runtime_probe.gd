extends SceneTree
var failures:Array[String]=[]
func _initialize():run.call_deferred()
func check(ok:bool,why:String):
	if not ok:failures.append(why)
func finish():
	for why in failures:push_error("PERFORMANCE_RUNTIME_FAIL "+why)
	if failures.is_empty():print("GENESIS_PERFORMANCE_RUNTIME_OK")
	quit(0 if failures.is_empty() else 1)
func run():
	var world=ClassDB.instantiate("GenesisWorld")
	check(world.has_method("ai_performance_preset") and world.has_method("set_ai_performance_preset") and world.has_method("advance_ticks_budgeted"),"missing native preset or budgeted tick API")
	if not failures.is_empty():finish();return
	check(world.ai_performance_preset()==1,"native default is not Balanced")
	check(world.set_player_mode(2) and world.begin_valley_demo() and world.set_player_mode(0),"valley fixture")
	var initial:String=world.snapshot_json()
	check(not world.set_ai_performance_preset(-1).is_empty() and world.ai_performance_preset()==1,"invalid preset accepted")
	for i in range(3):
		check(world.set_ai_performance_preset(i).is_empty(),"preset rejected")
		var status:Dictionary=JSON.parse_string(world.ai_status_json())
		var p:Dictionary=status.performance
		check(p.index==i and p.max_in_flight==[1,2,4][i] and p.timer_budget_ms==[8,16,32][i] and p.context_min==[2048,4096,8192][i] and p.context_max==[4096,8192,16384][i],"preset policy inconsistent")
		check(p.physical_workers==0 and status.limited_attempts==0 and status.profiles.is_empty() and world.snapshot_json()==initial,"setting dispatched or modified world")
	var expected=""
	for i in range(3):
		check(world.set_player_mode(2) and world.begin_valley_demo(),"world reset")
		check(world.set_ai_performance_preset(i).is_empty() and world.set_player_mode(0),"preset or role init")
		var completed:=0
		while completed<180:
			var requested:=mini(8,180-completed)
			var before:int=JSON.parse_string(world.snapshot_json()).tick
			var done:int=world.advance_ticks_budgeted(requested)
			check(done>=1 and done<=requested and int(JSON.parse_string(world.snapshot_json()).tick)==before+done,"budgeted step changed tick semantics or stalled")
			if done<=0:finish();return
			completed+=done
		var current:String=world.snapshot_json()
		if i==0:expected=current
		else:check(current==expected,"no-model world rules diverged across same number of ticks")
		check(JSON.parse_string(world.ai_status_json()).limited_attempts==0,"offline consumed request budget")
		print("PERFORMANCE_OFFLINE preset=",i," ticks=",completed)
	check(world.ai_performance_preset()==2 and world.set_player_mode(2) and world.begin_valley_demo() and world.ai_performance_preset()==2,"world replacement reset hardware preference")
	finish()
