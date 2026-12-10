extends Control

@onready var main_layout: VBoxContainer = $MarginContainer/MainLayout
@onready var header_node: Control = $MarginContainer/MainLayout/Header
@onready var title_label: Label = $MarginContainer/MainLayout/Header/TitleLabel
@onready var capital_label: Label = $MarginContainer/MainLayout/Header/CapitalLabel
@onready var order_info_label: Label = $MarginContainer/MainLayout/OrderCard/OrderInfoLabel
@onready var dialogue_label: Label = $MarginContainer/MainLayout/DialogueCard/DialogueLabel
@onready var action_buttons: VBoxContainer = $MarginContainer/MainLayout/ActionButtons

var order: Dictionary = {}
var item: Dictionary = {}
var final_price: float = 0.0
var buyer_name: String = "Cliente"
var location_name: String = "Punto de entrega"
var scheduled_total_min: float = -1.0

# Estado visual y de riesgo (Bloque 2.4)
var encounter_view: Control = null
var client_present: bool = false
var companions_count: int = 0
var risk_level: float = 0.0
var is_night_delivery: bool = false
var pulse_time: float = 0.0
var late_discount_applied: bool = false
var false_positive_tip: float = 0.0

func _ready() -> void:
	order = GameState.active_order
	if order.is_empty():
		dialogue_label.text = "No hay ninguna entrega activa."
		_add_button("Volver", _go_next_scene)
		return

	buyer_name = str(order.get("buyer_name", "Cliente"))
	item = order.get("item", {})
	final_price = float(order.get("agreed_price", item.get("sell_price", 0.0)))
	location_name = str(order.get("location", "Punto de entrega"))
	scheduled_total_min = float(order.get("scheduled_total_min", -1.0))

	var hour: int = GameState.get_current_hour()
	is_night_delivery = GameState.is_night or hour >= 20 or hour < 6
	risk_level = GameState.get_active_order_risk_level()

	var stop_num: int = GameState.current_route_completed_stops + 1
	var total_stops: int = maxi(1, GameState.current_route_total_stops)

	_build_encounter_view()
	_update_header()
	if total_stops > 1:
		title_label.text = "Parada %d/%d · %s" % [stop_num, total_stops, location_name]
	else:
		title_label.text = "Entrega en: %s" % location_name

	_update_order_info()
	_check_punctuality()

func _process(delta: float) -> void:
	pulse_time += delta * (5.2 if risk_level >= 0.55 else 3.2)
	if encounter_view:
		encounter_view.queue_redraw()

func _build_encounter_view() -> void:
	encounter_view = Control.new()
	encounter_view.custom_minimum_size = Vector2(0, 210)
	encounter_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	encounter_view.draw.connect(_on_encounter_draw)
	main_layout.add_child(encounter_view)
	if header_node and header_node.get_parent() == main_layout:
		main_layout.move_child(encounter_view, header_node.get_index() + 1)

func _update_header() -> void:
	capital_label.text = "🕒 %s | Capital: $%.0f | Meta: $%.0f/$%.0f" % [
		GameState.get_formatted_time(),
		GameState.capital,
		GameState.goal_progress,
		GameState.active_goal_target
	]

func _update_order_info() -> void:
	var cita_txt: String = ""
	if scheduled_total_min > 0.0:
		cita_txt = "\nCita acordada: %s" % _format_total_minutes(scheduled_total_min)
	order_info_label.text = "Cliente: %s | Producto: %s\nPrecio actual: $%.0f MXN%s" % [
		buyer_name,
		str(item.get("name", "Equipo")),
		final_price,
		cita_txt
	]

func _format_total_minutes(total_min: float) -> String:
	var mins_in_day: int = int(floor(total_min)) % 1440
	var hour_24: int = int(mins_in_day / 60)
	var minute: int = mins_in_day % 60
	var ampm: String = "AM" if hour_24 < 12 else "PM"
	var hour_12: int = hour_24 % 12
	if hour_12 == 0:
		hour_12 = 12
	return "%02d:%02d %s" % [hour_12, minute, ampm]

func _clear_buttons() -> void:
	for child in action_buttons.get_children():
		child.queue_free()

func _add_button(text: String, callback: Callable) -> void:
	var btn := Button.new()
	btn.text = text
	btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	btn.custom_minimum_size = Vector2(0, 42)
	btn.pressed.connect(callback)
	action_buttons.add_child(btn)

func _get_checklist_flag(key: String) -> bool:
	if order.has(key):
		return bool(order[key])
	if order.has("checklist") and typeof(order["checklist"]) == TYPE_DICTIONARY:
		var checklist: Dictionary = order["checklist"]
		if checklist.has(key):
			return bool(checklist[key])
	return true

# ==============================================================================
# FASE 1: PUNTUALIDAD (TEMPRANO / A TIEMPO / TARDE)
# ==============================================================================

func _check_punctuality() -> void:
	if scheduled_total_min <= 0.0:
		_start_client_encounter(0)
		return

	var now_min: float = GameState.get_total_game_minutes()
	var diff_min: int = int(round(now_min - scheduled_total_min))

	# 1. Llegaste demasiado temprano (> 15 min antes)
	if diff_min < -15:
		client_present = false
		var wait_min: int = absi(diff_min)
		dialogue_label.text = "Llegaste %d min antes de la cita (%s). %s todavía no llega al punto." % [
			wait_min,
			_format_total_minutes(scheduled_total_min),
			buyer_name
		]
		_clear_buttons()
		_add_button("💬 Escribir: \"¿Puedes vernos antes?\"", func(): _ask_client_early(wait_min))
		_add_button("⏳ Esperar hasta las %s (+%d min)" % [_format_total_minutes(scheduled_total_min), wait_min], func():
			GameState.advance_time(float(wait_min))
			_update_header()
			_start_client_encounter(0)
		)
		return

	# 2. Llegaste muy tarde (> 15 min después)
	if diff_min > 15:
		client_present = false
		dialogue_label.text = "Llegaste %d min tarde. %s ya se retiró del lugar y canceló la compra." % [
			diff_min,
			buyer_name
		]
		GameState.mark_chat_completed(int(order.get("chat_id", -1)))
		_clear_buttons()
		_add_button("Volver al auto (Venta perdida)", _cancel_sale)
		return

	# 3. A tiempo o retraso moderado (+6 a +15 min)
	_start_client_encounter(diff_min)

func _ask_client_early(wait_min: int) -> void:
	var arch_id: String = str(order.get("archetype_id", "serio"))
	var early_chance: float = 0.60 if arch_id == "urgido" else 0.35
	if randf() < early_chance:
		GameState.advance_time(5.0)
		_update_header()
		dialogue_label.text = "%s: \"¡Qué buena onda! Ya andaba cerca, aquí estoy en 5 min.\"" % buyer_name
		_clear_buttons()
		_add_button("Recibir al cliente", func(): _start_client_encounter(0))
	else:
		dialogue_label.text = "%s: \"Ahorita no puedo salir antes, nos vemos a la hora acordada (%s).\"" % [
			buyer_name,
			_format_total_minutes(scheduled_total_min)
		]
		_clear_buttons()
		_add_button("⏳ Esperar hasta las %s (+%d min)" % [_format_total_minutes(scheduled_total_min), wait_min], func():
			GameState.advance_time(float(wait_min))
			_update_header()
			_start_client_encounter(0)
		)

# ==============================================================================
# FASE 2: ENCUENTRO EN 1RA PERSONA, ACOMPAÑANTES Y RIESGO
# ==============================================================================

func _start_client_encounter(late_minutes: int) -> void:
	client_present = true
	var hour: int = GameState.get_current_hour()
	is_night_delivery = GameState.is_night or hour >= 20 or hour < 6

	# Determinar si el cliente viene acompañado (posible riesgo o falso positivo)
	var companion_chance: float = 0.15 + risk_level * 0.55 + (0.15 if is_night_delivery else 0.0)
	if randf() < companion_chance:
		companions_count = 2 if (risk_level >= 0.65 and randf() < 0.45) else 1
	else:
		companions_count = 0

	# Si hay acompañantes o es de noche, sube la tensión visual
	if companions_count > 0:
		risk_level = clampf(risk_level + 0.20, 0.0, 1.0)
	if is_night_delivery:
		risk_level = clampf(risk_level + 0.15, 0.0, 1.0)

	# Si llegó tarde (+6 a +15 min), primero enfrenta el reclamo por puntualidad
	if late_minutes >= 6 and not late_discount_applied:
		late_discount_applied = true
		var late_price: float = maxf(0.0, final_price - 100.0)
		dialogue_label.text = "%s: \"Llegaste %d min tarde, ya me iba a ir. Si me bajas $100 (en $%.0f) por la espera sí cerramos.\"" % [
			buyer_name,
			late_minutes,
			late_price
		]
		_clear_buttons()
		_add_button("Aceptar descuento por retraso ($%.0f)" % late_price, func():
			final_price = late_price
			_update_order_info()
			_show_approach_decision()
		)
		_add_button("No puedo bajarle · Cancelar venta", _cancel_sale)
		return

	_show_approach_decision()

func _show_approach_decision() -> void:
	var scene_desc: String = ""
	if companions_count == 0:
		scene_desc = "%s te saluda solo junto al punto acordado." % buyer_name
	elif companions_count == 1:
		scene_desc = "Ves a %s esperando acompañado de otra persona." % buyer_name
	else:
		scene_desc = "Ves a %s esperando junto con otras 2 personas." % buyer_name

	if is_night_delivery:
		scene_desc += " La zona está oscura y casi no pasa gente."

	if risk_level >= 0.45:
		scene_desc += "\n⚠️ Algo no te da buena espina... ¿Continúas con la entrega o abortas?"
		dialogue_label.text = scene_desc
		_clear_buttons()
		_add_button("📦 Acercarse y mostrar el equipo", _resolve_safety_and_evaluate)
		_add_button("🚶 Abortar entrega (retirarse seguro)", _abort_delivery)
	else:
		dialogue_label.text = scene_desc + "\nTe acercas para entregar el producto."
		_clear_buttons()
		_add_button("📦 Mostrar el equipo", _resolve_safety_and_evaluate)

func _resolve_safety_and_evaluate() -> void:
	# Probabilidad real de asalto (nunca 100% segura; +40% de noche)
	var robbery_chance: float = 0.0
	if risk_level >= 0.35 or companions_count > 0:
		robbery_chance = (risk_level * 0.45) + (0.15 if companions_count > 0 else 0.0)
		if is_night_delivery:
			robbery_chance += 0.40
		robbery_chance = clampf(robbery_chance, 0.0, 0.78)

	if robbery_chance > 0.0 and randf() < robbery_chance:
		_trigger_robbery()
		return

	# Falso positivo memorable: había tensión real pero el cliente resultó legítimo
	if risk_level >= 0.45:
		false_positive_tip = 100.0
		var excuse: String = "Perdón si te sacó de onda que viniera acompañado, es que traía efectivo y me dio nervios venir solo."
		if companions_count == 0:
			excuse = "Perdón por la hora y el perfil nuevo, apenas abrí mi cuenta para comprar esto. ¡Gracias por confiar!"
		dialogue_label.text = "%s: \"%s Toma $100 extra por las molestias.\"" % [buyer_name, excuse]
		risk_level = 0.0
		_clear_buttons()
		_add_button("Respirar aliviado y revisar equipo (+$100 propina)", _evaluate_package)
		return

	_evaluate_package()

func _trigger_robbery() -> void:
	# Pierde el equipo del inventario y hasta $250 de efectivo si traía capital
	var item_id: String = str(item.get("id", ""))
	for i in range(GameState.inventory.size() - 1, -1, -1):
		if str(GameState.inventory[i].get("id", "")) == item_id:
			GameState.inventory[i]["stock"] = int(GameState.inventory[i].get("stock", 1)) - 1
			if GameState.inventory[i]["stock"] <= 0:
				GameState.inventory.remove_at(i)
			break

	var cash_lost: float = minf(GameState.capital, 250.0)
	GameState.capital = maxf(0.0, GameState.capital - cash_lost)
	GameState.mark_chat_completed(int(order.get("chat_id", -1)))
	GameState.save_game()
	_update_header()

	dialogue_label.text = "🚨 ¡ERA UNA TRAMPA! Al sacar el %s te rodearon y te lo arrebataron junto con $%.0f MXN en efectivo. Lograste volver al auto a salvo." % [
		str(item.get("name", "equipo")),
		cash_lost
	]
	_clear_buttons()
	_add_button("Subir al auto y salir de ahí ->", _go_next_scene)

func _abort_delivery() -> void:
	GameState.mark_chat_completed(int(order.get("chat_id", -1)))
	dialogue_label.text = "Decidiste confiar en tu instinto y retirarte sin sacar el equipo. Perdiste la venta y la gasolina, pero tu producto y tu capital están a salvo."
	_clear_buttons()
	_add_button("Volver al auto ->", _go_next_scene)

# ==============================================================================
# FASE 3: EVALUACIÓN DE PAQUETE Y COBRO
# ==============================================================================

func _evaluate_package() -> void:
	var has_device: bool = _get_checklist_flag("has_device")
	var has_charger: bool = _get_checklist_flag("has_charger")

	if not has_device:
		dialogue_label.text = "%s: \"¿En serio olvidaste traer el equipo? Así no podemos cerrar el trato. Mejor lo cancelamos.\"" % buyer_name
		_clear_buttons()
		_add_button("Disculparse y continuar", _cancel_sale)
		return

	if not has_charger:
		var roll: float = randf()
		if roll < 0.25:
			dialogue_label.text = "%s: \"No trae cargador... La verdad así no me sirve, mejor cancelamos la compra.\"" % buyer_name
			_clear_buttons()
			_add_button("Entendido, continuar", _cancel_sale)
		elif roll < 0.75:
			var discounted_price: float = maxf(0.0, final_price - 150.0)
			dialogue_label.text = "%s: \"Oye, le falta el cargador. Si me haces $150 de descuento (en $%.0f) sí me lo llevo.\"" % [
				buyer_name,
				discounted_price
			]
			_clear_buttons()
			_add_button("Aceptar descuento ($%.0f)" % discounted_price, func():
				final_price = discounted_price
				_update_order_info()
				_show_payment_options()
			)
			_add_button("Rechazar y cancelar venta", _cancel_sale)
		else:
			dialogue_label.text = "%s: \"Veo que faltó el cargador, pero no te preocupes, tengo uno en casa. Te pago los $%.0f completos.\"" % [
				buyer_name,
				final_price
			]
			_show_payment_options()
		return

	# Reemplaza las últimas 5 líneas de _evaluate_package() por esto:
	var arch_id: String = str(order.get("archetype_id", "serio"))
	var haggle_chance: float = 0.55 if arch_id in ["regateador", "lowballer"] else 0.20
	if not late_discount_applied and false_positive_tip == 0.0 and final_price >= 300.0 and randf() < haggle_chance:
		_trigger_in_person_haggle()
		return

	dialogue_label.text = "%s: \"Todo se ve excelente y completo. ¿Cómo prefieres que te pague los $%.0f MXN?\"" % [
		buyer_name,
		final_price
	]
	_show_payment_options()

func _trigger_in_person_haggle() -> void:
	var cut: float = 200.0 if (final_price >= 800.0 and randf() < 0.5) else 100.0
	var haggle_price: float = maxf(0.0, final_price - cut)

	dialogue_label.text = "%s: \"Oye, ya viéndolo bien... solo traigo $%.0f MXN en la mano. ¿Me lo dejas así y cerramos de una vez?\"" % [
		buyer_name,
		haggle_price
	]
	_clear_buttons()
	_add_button("Aceptar $%.0f (-$%.0f)" % [haggle_price, cut], func():
		final_price = haggle_price
		_update_order_info()
		_show_payment_options()
	)
	_add_button("Mantenerme firme ($%.0f)" % final_price, func():
		if randf() < 0.65:
			dialogue_label.text = "%s: \"Está bien, no pasa nada, aquí traigo el resto. ¿Efectivo o transferencia?\"" % buyer_name
			_show_payment_options()
		else:
			dialogue_label.text = "%s: \"Ni modo, no me alcanza. Mejor paso, disculpa la vuelta.\"" % buyer_name
			GameState.mark_chat_completed(int(order.get("chat_id", -1)))
			_clear_buttons()
			_add_button("Volver al auto (Venta cancelada)", _cancel_sale)
	)
	_add_button("Cancelar venta", _cancel_sale)

func _show_payment_options() -> void:
	_clear_buttons()
	var total_receive: float = final_price + false_positive_tip
	_add_button("Cobrar en efectivo ($%.0f)" % total_receive, func(): _complete_sale("Efectivo"))
	_add_button("Cobrar por transferencia ($%.0f)" % total_receive, func(): _complete_sale("Transferencia"))

func _complete_sale(method: String) -> void:
	var cost: float = float(item.get("cost", 0.0))
	var total_received: float = final_price + false_positive_tip
	var profit: float = maxf(0.0, total_received - cost)

	GameState.capital += total_received
	GameState.goal_progress += profit
	GameState.contribute_to_goals(profit)

	var item_id: String = str(item.get("id", ""))
	for i in range(GameState.inventory.size() - 1, -1, -1):
		if str(GameState.inventory[i].get("id", "")) == item_id:
			GameState.inventory[i]["stock"] = int(GameState.inventory[i].get("stock", 1)) - 1
			if GameState.inventory[i]["stock"] <= 0:
				GameState.inventory.remove_at(i)
			break
	GameState.mark_chat_completed(int(order.get("chat_id", -1)))

	GameState.save_game()
	_update_header()

	var tip_str: String = "\n(Incluye +$%.0f de propina)" % false_positive_tip if false_positive_tip > 0.0 else ""
	dialogue_label.text = "¡Venta completada por %s!\nRecibiste: $%.0f MXN%s\nGanancia sumada a tu meta: +$%.0f MXN" % [
		method,
		total_received,
		tip_str,
		profit
	]
	_clear_buttons()

	if GameState.has_next_delivery_stop():
		var next_stop: Dictionary = GameState.delivery_queue[0]
		var next_num: int = GameState.current_route_completed_stops + 2
		_add_button("Siguiente parada (%d/%d: %s) ->" % [
			next_num,
			GameState.current_route_total_stops,
			String(next_stop.get("location", "Destino"))
		], _go_next_scene)
	elif GameState.inventory.is_empty():
		_add_button("Sin stock — Ir a surtir inventario", _go_next_scene)
	else:
		_add_button("Volver a casa (PhoneHub)", _go_next_scene)

func _cancel_sale() -> void:
	_go_next_scene()

func _go_next_scene() -> void:
	if GameState.complete_current_stop_and_advance():
		get_tree().change_scene_to_file("res://modules/driving/CarDashboard.tscn")
	else:
		var return_leg: Dictionary = GameState.get_leg_summary(GameState.current_route_origin_id, "base")
		GameState.advance_time(float(return_leg.get("estimated_min", 5)))
		GameState.finish_delivery_route()
		GameState.active_order = {}
		GameState.save_game()

		if GameState.inventory.is_empty():
			get_tree().change_scene_to_file("res://ui/InventoryApp.tscn")
		else:
			get_tree().change_scene_to_file("res://ui/PhoneHub.tscn")

# ==============================================================================
# DIBUJO VECTORIAL EN 1RA PERSONA (ESTILO MINI MOTORWAYS)
# ==============================================================================

func _draw_person_silhouette(cx: float, base_y: float, scale_f: float, col: Color) -> void:
	var head_r: float = 16.0 * scale_f
	var body_w: float = 46.0 * scale_f
	var body_h: float = 64.0 * scale_f
	var head_center := Vector2(cx, base_y - body_h - head_r - 4.0 * scale_f)

	# Hombros y torso
	var torso := PackedVector2Array([
		Vector2(cx - body_w * 0.42, base_y - body_h),
		Vector2(cx + body_w * 0.42, base_y - body_h),
		Vector2(cx + body_w * 0.55, base_y),
		Vector2(cx - body_w * 0.55, base_y)
	])
	encounter_view.draw_colored_polygon(torso, col)
	encounter_view.draw_circle(head_center, head_r, col)

func _on_encounter_draw() -> void:
	if not encounter_view:
		return
	var w: float = encounter_view.size.x
	var h: float = encounter_view.size.y
	if w <= 0.0 or h <= 0.0:
		return

	var hour: int = GameState.get_current_hour()
	var sky_col: Color = Color("#38bdf8")
	var ground_col: Color = Color("#475569")
	var lights_on: bool = false

	if hour >= 12 and hour < 18:
		sky_col = Color("#0284c7")
	elif hour >= 18 and hour < 20:
		sky_col = Color("#312e81")
		ground_col = Color("#334155")
		lights_on = true
	elif hour >= 20 or hour < 6:
		sky_col = Color("#020617")
		ground_col = Color("#0f172a")
		lights_on = true

	var horizon_y: float = h * 0.52
	encounter_view.draw_rect(Rect2(0.0, 0.0, w, horizon_y), sky_col)
	encounter_view.draw_rect(Rect2(0.0, horizon_y, w, h - horizon_y), ground_col)
	encounter_view.draw_line(Vector2(0.0, horizon_y), Vector2(w, horizon_y), Color("#1e293b"), 2.0)

	# Silueta urbana minimalista al fondo
	var b_col: Color = Color("#0f172a") if lights_on else Color("#334155")
	encounter_view.draw_rect(Rect2(w * 0.06, horizon_y - 44.0, 56.0, 44.0), b_col)
	encounter_view.draw_rect(Rect2(w * 0.22, horizon_y - 68.0, 74.0, 68.0), b_col)
	encounter_view.draw_rect(Rect2(w * 0.72, horizon_y - 54.0, 82.0, 54.0), b_col)

	# Poste de luz lateral
	var pole_x: float = w * 0.86
	encounter_view.draw_line(Vector2(pole_x, horizon_y + 18.0), Vector2(pole_x, 22.0), Color("#334155"), 4.0)
	encounter_view.draw_line(Vector2(pole_x, 22.0), Vector2(pole_x - 28.0, 22.0), Color("#334155"), 3.0)
	if lights_on:
		encounter_view.draw_circle(Vector2(pole_x - 28.0, 24.0), 26.0, Color(1.0, 0.86, 0.45, 0.18))
		encounter_view.draw_circle(Vector2(pole_x - 28.0, 24.0), 6.0, Color(1.0, 0.94, 0.75, 0.9))

	# Siluetas del cliente y acompañantes
	var base_y: float = h - 12.0
	if client_present:
		if companions_count >= 1:
			_draw_person_silhouette(w * 0.34, base_y - 8.0, 0.86, Color("#1e293b"))
		if companions_count >= 2:
			_draw_person_silhouette(w * 0.66, base_y - 8.0, 0.86, Color("#1e293b"))
		_draw_person_silhouette(w * 0.50, base_y, 1.05, Color("#0f172a"))
	else:
		var font: Font = ThemeDB.fallback_font
		encounter_view.draw_string(font, Vector2(0.0, h * 0.76), "Punto vacío · Esperando al cliente...", HORIZONTAL_ALIGNMENT_CENTER, w, 13, Color("#cbd5e1"))

	# Borde exterior y parpadeo rojo de tensión psicológica
	encounter_view.draw_rect(Rect2(0.0, 0.0, w, h), Color("#334155"), false, 2.0)
	if risk_level >= 0.35:
		var pulse: float = (sin(pulse_time) * 0.5 + 0.5) * risk_level
		var alpha: float = clampf(0.16 + pulse * 0.44, 0.0, 0.62)
		var border_col := Color(0.75, 0.04, 0.08, alpha)
		var bw: float = 10.0 + risk_level * 10.0
		encounter_view.draw_rect(Rect2(0.0, 0.0, w, bw), border_col)
		encounter_view.draw_rect(Rect2(0.0, h - bw, w, bw), border_col)
		encounter_view.draw_rect(Rect2(0.0, 0.0, bw, h), border_col)
		encounter_view.draw_rect(Rect2(w - bw, 0.0, bw, h), border_col)
