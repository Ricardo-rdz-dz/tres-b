extends Control

@onready var main_layout: VBoxContainer = $MarginContainer/MainLayout
@onready var destination_label: Label = $MarginContainer/MainLayout/StatusBar/DestinationLabel
@onready var capital_label: Label = $MarginContainer/MainLayout/StatusBar/CapitalLabel
@onready var windshield: Control = $MarginContainer/MainLayout/Windshield
@onready var road_status_label: Label = $MarginContainer/MainLayout/Windshield/CenterContainer/RoadStatusLabel
@onready var progress_bar: ProgressBar = $MarginContainer/MainLayout/ProgressBar
@onready var notification_panel: PanelContainer = $MarginContainer/MainLayout/NotificationPanel
@onready var arrive_btn: Button = $MarginContainer/MainLayout/ArriveButton

@onready var engine_audio: AudioStreamPlayer = get_node_or_null("EngineAudio")
@onready var notification_audio: AudioStreamPlayer = get_node_or_null("NotificationAudio")
@onready var fine_audio: AudioStreamPlayer = get_node_or_null("FineAudio")

var progress: float = 0.0
var base_speed: float = 2.5
var is_driving: bool = true
var is_speeding: bool = false

# Slow-Motion Táctico (FEAT-02)
var decision_time_scale: float = 1.0
var active_decision_type: String = "" # "", "traffic", "message"
var decision_timeout: float = 0.0

# Control de eventos en ruta
var traffic_checked: bool = false
var traffic_slowdown_timer: float = 0.0
var traffic_delay_min: int = 0
var message_checked: bool = false
var is_late_message: bool = false

# Datos del tramo actual
var total_leg_km: float = 2.0
var total_leg_min: float = 5.0
var destination_name: String = "Punto de entrega"
var scheduled_total_min: float = -1.0
var pending_km_consumption: float = 0.0
var speeding_elapsed: float = 0.0
var speeding_fine_rolled: bool = false
var time_saved_factor: float = 1.0

# HUD de Reloj/Cita (FEAT-03)
var clock_now_label: Label = null
var appointment_label: Label = null
var eta_status_label: Label = null
var traffic_badge_label: Label = null

# Tarjeta flotante de decisión (sin aplastar el tablero)
var decision_card: PanelContainer = null
var decision_title_label: Label = null
var decision_body_label: Label = null
var decision_btn_1: Button = null
var decision_btn_2: Button = null

# Infoentretenimiento y Controles de Cabina
var gps_canvas: Control = null
var speed_toggle_btn: Button = null
var refuel_btn: Button = null
var repair_btn: Button = null

func _ready() -> void:
	GameState.is_driving_clock_mode = true

	# Ocultamos los paneles viejos redundantes para dar espacio limpio
	notification_panel.visible = false
	progress_bar.visible = false
	arrive_btn.visible = false
	arrive_btn.pressed.connect(_on_arrive_pressed)

	var leg: Dictionary = GameState.active_order.get("leg", {})
	var stop_num: int = GameState.current_route_completed_stops + 1
	var total_stops: int = maxi(1, GameState.current_route_total_stops)
	destination_name = str(GameState.active_order.get("location", "el punto de entrega"))
	total_leg_km = maxf(0.5, float(leg.get("distance_km", 2.0)))
	total_leg_min = maxf(2.0, float(leg.get("estimated_min", 5.0)))
	scheduled_total_min = float(GameState.active_order.get("scheduled_total_min", -1.0))

	# Duración pausada (~15s por km, entre 38s y 75s a 50 km/h)
	var target_drive_seconds: float = clampf(total_leg_km * 15.0, 38.0, 75.0)
	base_speed = 100.0 / target_drive_seconds

	if total_stops > 1:
		destination_label.text = "Parada %d/%d · %s" % [stop_num, total_stops, destination_name]
	else:
		destination_label.text = "Destino: %s" % destination_name

	_build_time_hud()
	_build_floating_decision_card()
	_build_infotainment_ui()
	_update_capital()
	_update_service_buttons()
	_update_time_hud()

	road_status_label.text = "En camino a 50 km/h..."
	_sync_road_view()
	if engine_audio:
		engine_audio.play()

func _exit_tree() -> void:
	GameState.is_driving_clock_mode = false

func _build_time_hud() -> void:
	var hud_panel := PanelContainer.new()
	hud_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var hud_box := VBoxContainer.new()
	hud_box.add_theme_constant_override("separation", 4)
	hud_panel.add_child(hud_box)

	# Fila 1: Hora actual grande vs. Hora de Cita
	var top_row := HBoxContainer.new()
	hud_box.add_child(top_row)

	clock_now_label = Label.new()
	clock_now_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clock_now_label.add_theme_font_size_override("font_size", 20)
	clock_now_label.add_theme_color_override("font_color", Color("#f8fafc"))
	top_row.add_child(clock_now_label)

	appointment_label = Label.new()
	appointment_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	appointment_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	appointment_label.add_theme_font_size_override("font_size", 18)
	appointment_label.add_theme_color_override("font_color", Color("#38bdf8"))
	top_row.add_child(appointment_label)

	# Fila 2: Llegada proyectada (semáforo) + Badge de tráfico
	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 8)
	hud_box.add_child(bottom_row)

	eta_status_label = Label.new()
	eta_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	eta_status_label.add_theme_font_size_override("font_size", 14)
	bottom_row.add_child(eta_status_label)

	traffic_badge_label = Label.new()
	traffic_badge_label.visible = false
	traffic_badge_label.add_theme_font_size_override("font_size", 13)
	traffic_badge_label.add_theme_color_override("font_color", Color("#fb923c"))
	bottom_row.add_child(traffic_badge_label)

	# Insertar arriba del todo (índice 0, encima de StatusBar)
	main_layout.add_child(hud_panel)
	main_layout.move_child(hud_panel, 0)

func _build_floating_decision_card() -> void:
	decision_card = PanelContainer.new()
	decision_card.visible = false
	decision_card.set_anchors_preset(Control.PRESET_TOP_WIDE)
	decision_card.offset_left = 12.0
	decision_card.offset_right = -12.0
	decision_card.offset_top = 12.0

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.08, 0.14, 0.94)
	style.border_color = Color("#f59e0b")
	style.set_border_width_all(2)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(12)
	decision_card.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	decision_card.add_child(vbox)

	decision_title_label = Label.new()
	decision_title_label.add_theme_font_size_override("font_size", 15)
	decision_title_label.add_theme_color_override("font_color", Color("#fbbf24"))
	decision_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(decision_title_label)

	decision_body_label = Label.new()
	decision_body_label.add_theme_font_size_override("font_size", 14)
	decision_body_label.add_theme_color_override("font_color", Color("#f1f5f9"))
	decision_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(decision_body_label)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	vbox.add_child(btn_row)

	decision_btn_1 = Button.new()
	decision_btn_1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	decision_btn_1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	decision_btn_1.custom_minimum_size = Vector2(0, 46)
	decision_btn_1.pressed.connect(_on_decision_btn_1_pressed)
	btn_row.add_child(decision_btn_1)

	decision_btn_2 = Button.new()
	decision_btn_2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	decision_btn_2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	decision_btn_2.custom_minimum_size = Vector2(0, 46)
	decision_btn_2.pressed.connect(_on_decision_btn_2_pressed)
	btn_row.add_child(decision_btn_2)

	if windshield:
		windshield.add_child(decision_card)

func _build_infotainment_ui() -> void:
	var info_panel := PanelContainer.new()
	info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	info_panel.add_child(vbox)

	gps_canvas = Control.new()
	gps_canvas.custom_minimum_size = Vector2(0, 62)
	gps_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gps_canvas.draw.connect(_on_gps_draw)
	vbox.add_child(gps_canvas)

	var controls_row := HBoxContainer.new()
	controls_row.add_theme_constant_override("separation", 6)
	vbox.add_child(controls_row)

	speed_toggle_btn = Button.new()
	speed_toggle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed_toggle_btn.text = "⚡ Acelerar a 65 km/h"
	speed_toggle_btn.pressed.connect(_on_speed_toggle_pressed)
	controls_row.add_child(speed_toggle_btn)

	refuel_btn = Button.new()
	refuel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refuel_btn.pressed.connect(_on_refuel_pressed)
	controls_row.add_child(refuel_btn)

	repair_btn = Button.new()
	repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repair_btn.pressed.connect(_on_repair_pressed)
	controls_row.add_child(repair_btn)

	main_layout.add_child(info_panel)
	if windshield and windshield.get_parent() == main_layout:
		main_layout.move_child(info_panel, windshield.get_index() + 1)

func _format_total_minutes(total_min: float) -> String:
	var mins_in_day: int = int(floor(total_min)) % 1440
	var hour_24: int = int(mins_in_day / 60)
	var minute: int = mins_in_day % 60
	var ampm: String = "AM" if hour_24 < 12 else "PM"
	var hour_12: int = hour_24 % 12
	if hour_12 == 0:
		hour_12 = 12
	return "%02d:%02d %s" % [hour_12, minute, ampm]

func _get_current_eta_min() -> int:
	if progress >= 100.0:
		return 0
	var ratio: float = clampf(progress / 100.0, 0.0, 1.0)
	var effective_total: float = (total_leg_min + float(traffic_delay_min)) * time_saved_factor
	return maxi(1, int(ceil(effective_total * (1.0 - ratio))))

func _is_running_late() -> bool:
	if scheduled_total_min > 0.0:
		var projected_arrival: float = GameState.get_total_game_minutes() + float(_get_current_eta_min())
		return projected_arrival > (scheduled_total_min + 1.0)
	return traffic_delay_min > 0

func _update_time_hud() -> void:
	if not clock_now_label:
		return

	var slow_tag: String = "  ⏳ 0.25x" if active_decision_type != "" else ""
	clock_now_label.text = "🕒 %s%s" % [GameState.get_formatted_time(), slow_tag]

	var eta_min: int = _get_current_eta_min()
	var projected_min: float = GameState.get_total_game_minutes() + float(eta_min)
	var projected_str: String = _format_total_minutes(projected_min)

	if scheduled_total_min > 0.0:
		appointment_label.text = "🎯 CITA: %s" % _format_total_minutes(scheduled_total_min)
		var diff_min: int = int(round(projected_min - scheduled_total_min))
		if diff_min <= -2:
			eta_status_label.text = "Llegas ~%s (A tiempo)" % projected_str
			eta_status_label.add_theme_color_override("font_color", Color("#22c55e"))
		elif diff_min <= 2:
			eta_status_label.text = "Llegas ~%s (Justo a tiempo)" % projected_str
			eta_status_label.add_theme_color_override("font_color", Color("#f59e0b"))
		else:
			eta_status_label.text = "Llegas ~%s (+%d min tarde)" % [projected_str, diff_min]
			eta_status_label.add_theme_color_override("font_color", Color("#ef4444"))
	else:
		appointment_label.text = "🎯 ENTREGA DIRECTA"
		eta_status_label.text = "Llegada aprox: ~%s (%d min)" % [projected_str, eta_min]
		eta_status_label.add_theme_color_override("font_color", Color("#38bdf8"))

	if traffic_delay_min > 0 and progress < 100.0:
		traffic_badge_label.visible = true
		traffic_badge_label.text = "⚠️ +%d MIN TRÁFICO" % traffic_delay_min
	else:
		traffic_badge_label.visible = false

func _enter_decision_slow_mo(decision_type: String, timeout_sec: float = 14.0) -> void:
	active_decision_type = decision_type
	decision_time_scale = 0.25
	decision_timeout = timeout_sec
	decision_card.visible = true
	_sync_road_view()
	_update_time_hud()

func _exit_decision_slow_mo() -> void:
	active_decision_type = ""
	decision_time_scale = 1.0
	decision_timeout = 0.0
	decision_card.visible = false
	_sync_road_view()
	_update_time_hud()

func _process(delta: float) -> void:
	_update_time_hud()
	if gps_canvas:
		gps_canvas.queue_redraw()

	if not is_driving:
		return

	# Temporizador de seguridad por si el jugador ignora la tarjeta en cámara lenta
	if active_decision_type != "":
		decision_timeout -= delta
		if decision_timeout <= 0.0:
			road_status_label.text = "No respondiste a tiempo. Sigues avanzando..."
			_exit_decision_slow_mo()

	var scaled_delta: float = delta * decision_time_scale

	if traffic_slowdown_timer > 0.0:
		traffic_slowdown_timer = maxf(0.0, traffic_slowdown_timer - scaled_delta)
		if traffic_slowdown_timer == 0.0:
			road_status_label.text = "El tráfico se despejó. Retomando ritmo..."
			_sync_road_view()

	var fuel_penalty: float = 0.35 if GameState.fuel_level <= 0.1 else 1.0
	var traffic_penalty: float = 0.45 if traffic_slowdown_timer > 0.0 else 1.0
	var speed_mult: float = 1.50 if (is_speeding and GameState.fuel_level > 0.1) else 1.0
	var delta_progress: float = base_speed * speed_mult * fuel_penalty * traffic_penalty * scaled_delta

	var prev_progress: float = progress
	progress = minf(100.0, progress + delta_progress)

	# Reloj Maestro sincronizado
	var actual_delta_pct: float = progress - prev_progress
	var effective_trip_min: float = (total_leg_min + float(traffic_delay_min)) * time_saved_factor
	GameState.advance_time(effective_trip_min * (actual_delta_pct / 100.0))

	# Consumo real de km y gasolina en vivo
	pending_km_consumption += total_leg_km * (actual_delta_pct / 100.0)
	if pending_km_consumption >= 0.1:
		var steps: float = floor(pending_km_consumption * 10.0) / 10.0
		pending_km_consumption -= steps
		GameState.consume_vehicle_distance(steps)
		_update_service_buttons()

	# Chequeo de multa por exceso de velocidad (30% tras mantener 65 km/h)
	if is_speeding and not speeding_fine_rolled:
		speeding_elapsed += scaled_delta
		time_saved_factor = 0.75
		if speeding_elapsed >= 4.0:
			speeding_fine_rolled = true
			if randf() < 0.30:
				GameState.capital = maxf(0.0, GameState.capital - 500.0)
				_update_capital()
				_update_service_buttons()
				is_speeding = false
				_sync_road_view()
				if fine_audio:
					fine_audio.play()
				road_status_label.text = "¡Radar de tránsito! Multa -$500 por ir a 65 km/h"

	# Evento 1: Alerta de tráfico / choque al 28% (50% probabilidad)
	if not traffic_checked and progress >= 28.0:
		traffic_checked = true
		if randf() < 0.50:
			_trigger_traffic_event()

	# Evento 2: Mensaje del cliente al 62% (30% a tiempo, 80% con retraso)
	if not message_checked and progress >= 62.0 and active_decision_type == "":
		message_checked = true
		var msg_chance: float = 0.80 if _is_running_late() else 0.30
		if randf() < msg_chance:
			_trigger_client_message()

	# Llegada al 100%
	if progress >= 100.0:
		if pending_km_consumption > 0.01:
			GameState.consume_vehicle_distance(pending_km_consumption)
			pending_km_consumption = 0.0
		is_driving = false
		is_speeding = false
		_exit_decision_slow_mo()
		_update_service_buttons()
		road_status_label.text = "¡Llegaste a %s!" % destination_name
		if engine_audio:
			engine_audio.stop()
		if speed_toggle_btn:
			speed_toggle_btn.disabled = true
		arrive_btn.visible = true

func _trigger_traffic_event() -> void:
	traffic_delay_min = randi_range(5, 10)
	traffic_slowdown_timer = 7.0
	var causes: Array[String] = [
		"Choque en el bulevar",
		"Semáforo descompuesto",
		"Tráfico pesado en la zona"
	]
	var cause: String = causes[randi() % causes.size()]
	decision_title_label.text = "⚠️ %s (+%d MIN)" % [cause.to_upper(), traffic_delay_min]
	decision_body_label.text = "El tráfico retrasará tu llegada. ¿Quieres pisarle para recuperar tiempo?"
	decision_btn_1.text = "⚡ Acelerar a 65 km/h\n(30% riesgo multa)"
	decision_btn_2.text = "🚗 Seguir a 50 km/h\n(Sin multa)"
	road_status_label.text = "Tráfico detectado (+%d min)..." % traffic_delay_min
	_enter_decision_slow_mo("traffic", 14.0)
	if notification_audio:
		notification_audio.play()

func _trigger_client_message() -> void:
	var buyer: String = str(GameState.active_order.get("buyer_name", "El cliente"))
	var eta: int = _get_current_eta_min()
	is_late_message = _is_running_late()
	var minutes_until_appt: float = scheduled_total_min - GameState.get_total_game_minutes() if scheduled_total_min > 0.0 else 0.0

	if is_late_message:
		decision_title_label.text = "⚠️ MENSAJE DE %s" % buyer.to_upper()
		decision_body_label.text = "\"¿Te falta mucho? Ya llevo rato esperando...\""
		decision_btn_1.text = "Avisar (~%d min)\nManejando (30%% multa)" % eta
		decision_btn_2.text = "Orillarse seguro\nAvisar (~%d min)" % eta
	elif minutes_until_appt > 15.0:
		decision_title_label.text = "💬 MENSAJE DE %s" % buyer.to_upper()
		decision_body_label.text = "\"¿Todo bien? Nos vemos a las %s.\"" % _format_total_minutes(scheduled_total_min)
		decision_btn_1.text = "Confirmar manejando\n(30% multa)"
		decision_btn_2.text = "Orillarse seguro\n(+1 min)"
	else:
		decision_title_label.text = "💬 MENSAJE DE %s" % buyer.to_upper()
		decision_body_label.text = "\"¿Ya vienes en camino? Aquí te espero.\""
		decision_btn_1.text = "Responder manejando\n(30% multa)"
		decision_btn_2.text = "Orillarse seguro\n(+1 min)"

	_enter_decision_slow_mo("message", 14.0)
	if notification_audio:
		notification_audio.play()
func _on_decision_btn_1_pressed() -> void:
	var current_type: String = active_decision_type
	_exit_decision_slow_mo()

	if current_type == "traffic":
		if GameState.fuel_level > 0.1:
			is_speeding = true
			_sync_road_view()
			road_status_label.text = "Acelerando a 65 km/h para recuperar tiempo..."
		else:
			road_status_label.text = "¡Sin gasolina! No puedes acelerar."
	elif current_type == "message":
		_handle_answer_driving()

func _on_decision_btn_2_pressed() -> void:
	var current_type: String = active_decision_type
	_exit_decision_slow_mo()

	if current_type == "traffic":
		is_speeding = false
		_sync_road_view()
		road_status_label.text = "Mantienes 50 km/h con calma..."
	elif current_type == "message":
		_handle_pull_over()

func _handle_answer_driving() -> void:
	var eta: int = _get_current_eta_min()
	if randf() < 0.30:
		GameState.capital = maxf(0.0, GameState.capital - 500.0)
		_update_capital()
		_update_service_buttons()
		if fine_audio:
			fine_audio.play()
		road_status_label.text = "¡Te vio tránsito! Multa de -$500 MXN"
	else:
		if is_late_message:
			road_status_label.text = "Avisaste que llegas en ~%d min. El cliente te espera." % eta
		else:
			road_status_label.text = "Contestaste rápido sin percances. Sigues avanzando..."

func _handle_pull_over() -> void:
	var eta: int = _get_current_eta_min()
	is_driving = false
	_sync_road_view()
	if engine_audio:
		engine_audio.stream_paused = true
	road_status_label.text = "Te orillaste de forma segura para contestar..."

	GameState.advance_time(1.0)
	await get_tree().create_timer(2.0).timeout

	if is_late_message:
		road_status_label.text = "Avisaste (~%d min). Retomando el camino..." % eta
	else:
		road_status_label.text = "Mensaje enviado. Retomando el camino..."
	is_driving = true
	_sync_road_view()
	if engine_audio:
		engine_audio.stream_paused = false

func _on_gps_draw() -> void:
	if not gps_canvas:
		return
	var w: float = gps_canvas.size.x
	var h: float = gps_canvas.size.y
	if w <= 0.0 or h <= 0.0:
		return

	var font: Font = ThemeDB.fallback_font
	gps_canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color("#0b1220"))
	var border_col: Color = Color("#f59e0b") if traffic_slowdown_timer > 0.0 else Color("#1e3a5f")
	gps_canvas.draw_rect(Rect2(0.0, 0.0, w, h), border_col, false, 1.5)

	var ratio: float = clampf(progress / 100.0, 0.0, 1.0)
	var km_left: float = maxf(0.0, total_leg_km * (1.0 - ratio))
	var eta_min: int = _get_current_eta_min()

	var gps_header: String = "GPS · %.1f km restantes · ETA ~%d min" % [km_left, eta_min]
	var header_col: Color = Color("#f59e0b") if traffic_slowdown_timer > 0.0 else Color("#38bdf8")
	gps_canvas.draw_string(font, Vector2(10.0, 18.0), gps_header, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, header_col)

	var start_x: float = 18.0
	var end_x: float = w - 18.0
	var line_y: float = 38.0
	var car_x: float = lerpf(start_x, end_x, ratio)

	gps_canvas.draw_line(Vector2(start_x, line_y), Vector2(end_x, line_y), Color("#1e293b"), 5.0)
	var route_col: Color = Color("#f59e0b") if traffic_slowdown_timer > 0.0 else Color("#38bdf8")
	gps_canvas.draw_line(Vector2(start_x, line_y), Vector2(car_x, line_y), route_col, 5.0)

	gps_canvas.draw_circle(Vector2(start_x, line_y), 5.0, Color("#64748b"))
	gps_canvas.draw_circle(Vector2(end_x, line_y), 6.0, Color("#22c55e"))
	var car_col: Color = Color("#ef4444") if is_speeding else Color("#f59e0b")
	gps_canvas.draw_circle(Vector2(car_x, line_y), 7.0, car_col)
	gps_canvas.draw_circle(Vector2(car_x, line_y), 3.0, Color("#0f172a"))

	gps_canvas.draw_string(font, Vector2(10.0, 56.0), "Salida", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("#64748b"))
	var dest_short: String = destination_name.left(20)
	gps_canvas.draw_string(font, Vector2(w - 135.0, 56.0), dest_short, HORIZONTAL_ALIGNMENT_RIGHT, 125.0, 10, Color("#cbd5e1"))

func _update_capital() -> void:
	capital_label.text = "Capital: $%.0f" % GameState.capital

func _update_service_buttons() -> void:
	if refuel_btn:
		var cost: float = GameState.get_refuel_cost()
		if cost <= 0.0:
			refuel_btn.text = "⛽ 100%"
			refuel_btn.disabled = true
		else:
			refuel_btn.text = "⛽ Gas ($%.0f)" % cost
			refuel_btn.disabled = GameState.capital < cost

	if repair_btn:
		repair_btn.visible = GameState.needs_maintenance
		repair_btn.text = "🔧 Taller ($%.0f)" % GameState.service_cost
		repair_btn.disabled = GameState.capital < GameState.service_cost

func _sync_road_view() -> void:
	if windshield:
		if "is_moving" in windshield:
			windshield.is_moving = is_driving
		if "is_speeding" in windshield:
			windshield.is_speeding = is_speeding
		if "time_scale" in windshield:
			windshield.time_scale = decision_time_scale
		if "current_speed_kmh" in windshield:
			if traffic_slowdown_timer > 0.0:
				windshield.current_speed_kmh = 25
			else:
				windshield.current_speed_kmh = 65 if is_speeding else 50
	if speed_toggle_btn:
		speed_toggle_btn.text = "🚗 Bajar a 50 km/h" if is_speeding else "⚡ Acelerar a 65 km/h"

func _on_speed_toggle_pressed() -> void:
	if not is_driving:
		return
	if GameState.fuel_level <= 0.1:
		road_status_label.text = "¡Sin gasolina! Carga combustible para acelerar."
		return
	is_speeding = not is_speeding
	_sync_road_view()
	if is_speeding:
		road_status_label.text = "Acelerando a 65 km/h (30% riesgo de multa)..."
	else:
		road_status_label.text = "Regresaste al límite seguro (50 km/h)."

func _on_refuel_pressed() -> void:
	if GameState.refuel_vehicle():
		_update_capital()
		_update_service_buttons()
		road_status_label.text = "⛽ Tanque lleno al 100%. ¡A darle!"

func _on_repair_pressed() -> void:
	if GameState.repair_vehicle():
		_update_capital()
		_update_service_buttons()
		road_status_label.text = "🔧 Servicio de taller completado."

func _on_arrive_pressed() -> void:
	GameState.is_driving_clock_mode = false
	get_tree().change_scene_to_file("res://modules/delivery/DeliveryScene.tscn")
