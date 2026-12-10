extends ColorRect

var is_moving: bool = true
var speed: float = 0.55
var offset: float = 0.0
var bob_time: float = 0.0

# Controlados por CarDashboard
var current_speed_kmh: int = 50
var is_speeding: bool = false
var time_scale: float = 1.0
var tension_pulse_time: float = 0.0

# Valores suavizados para las agujas del tablero
var _display_speed: float = 0.0
var _display_rpm: float = 0.8

func _process(delta: float) -> void:
	var speed_mult: float = 1.65 if is_speeding else 1.0
	if is_moving:
		offset = fmod(offset + delta * speed * speed_mult * time_scale, 1.0)
		bob_time += delta * (12.0 if is_speeding else 9.0) * time_scale

	# Animación suave de agujas (Velocímetro y Tacómetro)
	var target_speed: float = float(current_speed_kmh) if is_moving else 0.0
	var target_rpm: float = 0.8 # Ralentí (~800 RPM)
	if is_moving:
		if current_speed_kmh <= 30:
			target_rpm = 1.8
		elif is_speeding:
			target_rpm = 3.8 + sin(bob_time * 0.7) * 0.12
		else:
			target_rpm = 2.4 + sin(bob_time * 0.5) * 0.06

	_display_speed = lerpf(_display_speed, target_speed, clampf(delta * 5.0, 0.0, 1.0))
	_display_rpm = lerpf(_display_rpm, target_rpm, clampf(delta * 5.0, 0.0, 1.0))

	tension_pulse_time += delta * 3.8
	queue_redraw()

func _get_environment_palette(hour: int) -> Dictionary:
	if hour >= 6 and hour < 12:
		return {
			"sky_top": Color("#38bdf8"),
			"sky_horizon": Color("#bae6fd"),
			"ground": Color("#64748b"),
			"road": Color("#334155"),
			"lights_on": false
		}
	elif hour >= 12 and hour < 18:
		return {
			"sky_top": Color("#0284c7"),
			"sky_horizon": Color("#7dd3fc"),
			"ground": Color("#475569"),
			"road": Color("#334155"),
			"lights_on": false
		}
	elif hour >= 18 and hour < 20:
		return {
			"sky_top": Color("#312e81"),
			"sky_horizon": Color("#f97316"),
			"ground": Color("#334155"),
			"road": Color("#1e293b"),
			"lights_on": true
		}
	else:
		return {
			"sky_top": Color("#020617"),
			"sky_horizon": Color("#1e293b"),
			"ground": Color("#0f172a"),
			"road": Color("#1e293b"),
			"lights_on": true
		}

func _draw_gauge(center: Vector2, radius: float, value: float, max_val: float, accent_col: Color, value_text: String, unit_text: String, redline_start: float = 1.0) -> void:
	var font: Font = ThemeDB.fallback_font
	var start_a: float = deg_to_rad(135.0)
	var end_a: float = deg_to_rad(405.0)
	var ratio: float = clampf(value / max_val, 0.0, 1.0)

	# Fondo y aro exterior del reloj
	draw_circle(center, radius, Color("#020617"))
	draw_arc(center, radius, 0.0, TAU, 36, Color("#334155"), 2.0, true)

	# Pista base del medidor
	draw_arc(center, radius - 6.0, start_a, end_a, 28, Color("#1e293b"), 4.5, true)

	# Zona roja (ej. altas RPM o exceso de velocidad)
	if redline_start < 1.0:
		var red_a: float = lerpf(start_a, end_a, redline_start)
		draw_arc(center, radius - 6.0, red_a, end_a, 10, Color("#dc2626"), 4.5, true)

	# Arco iluminado hasta el valor actual
	var val_a: float = lerpf(start_a, end_a, ratio)
	if ratio > 0.01:
		draw_arc(center, radius - 6.0, start_a, val_a, 24, accent_col, 4.5, true)

	# Marcas (ticks) alrededor del dial
	var tick_count: int = 6
	for i in range(tick_count + 1):
		var a: float = lerpf(start_a, end_a, float(i) / float(tick_count))
		var p1: Vector2 = center + Vector2(cos(a), sin(a)) * (radius - 13.0)
		var p2: Vector2 = center + Vector2(cos(a), sin(a)) * (radius - 8.5)
		draw_line(p1, p2, Color("#64748b"), 1.5)

	# Aguja
	var needle_tip: Vector2 = center + Vector2(cos(val_a), sin(val_a)) * (radius - 11.0)
	draw_line(center, needle_tip, Color("#f87171"), 2.2)
	draw_circle(center, 3.5, Color("#e2e8f0"))

	# Lectura digital centrada en la parte inferior del dial
	draw_string(font, center + Vector2(-radius, radius * 0.42), value_text, HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 13, accent_col)
	draw_string(font, center + Vector2(-radius, radius * 0.72), unit_text, HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 9, Color("#94a3b8"))

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return

	var hour: int = GameState.get_current_hour()
	var palette: Dictionary = _get_environment_palette(hour)
	var lights_on: bool = bool(palette["lights_on"])
	var horizon_y: float = h * 0.38

	# 1. Cielo y terreno
	draw_rect(Rect2(0.0, 0.0, w, horizon_y * 0.65), palette["sky_top"])
	draw_rect(Rect2(0.0, horizon_y * 0.65, w, horizon_y * 0.35 + 2.0), palette["sky_horizon"])
	draw_rect(Rect2(0.0, horizon_y, w, h - horizon_y), palette["ground"])

	if hour >= 20 or hour < 6:
		var stars: Array[Vector2] = [
			Vector2(0.12, 0.08), Vector2(0.28, 0.14), Vector2(0.47, 0.06),
			Vector2(0.68, 0.12), Vector2(0.84, 0.07), Vector2(0.91, 0.18)
		]
		for s in stars:
			draw_circle(Vector2(w * s.x, h * s.y), 1.5, Color(0.95, 0.98, 1.0, 0.7))

	# 2. Carretera en perspectiva
	var road_top_w: float = w * 0.14
	var road_bot_w: float = w * 0.86
	var road_poly := PackedVector2Array([
		Vector2(w * 0.5 - road_top_w * 0.5, horizon_y),
		Vector2(w * 0.5 + road_top_w * 0.5, horizon_y),
		Vector2(w * 0.5 + road_bot_w * 0.5, h),
		Vector2(w * 0.5 - road_bot_w * 0.5, h)
	])
	draw_colored_polygon(road_poly, palette["road"])
	draw_line(road_poly[0], road_poly[3], Color(0.9, 0.94, 0.98, 0.45), 2.0)
	draw_line(road_poly[1], road_poly[2], Color(0.9, 0.94, 0.98, 0.45), 2.0)

	# 3. Postes de luz
	var pole_count: int = 5
	for i in range(pole_count):
		var t: float = fmod((float(i) / float(pole_count)) + offset, 1.0)
		var depth: float = t * t
		var y_base: float = lerpf(horizon_y, h * 0.82, depth)
		var half_road: float = lerpf(road_top_w * 0.5, road_bot_w * 0.5, depth)
		var margin: float = lerpf(8.0, 28.0, depth)
		var pole_h: float = lerpf(14.0, 100.0, depth)
		var pole_w: float = lerpf(1.5, 4.5, depth)
		var pole_color: Color = Color("#475569") if not lights_on else Color("#334155")

		for side in [-1.0, 1.0]:
			var px: float = w * 0.5 + side * (half_road + margin)
			var top_pt := Vector2(px, y_base - pole_h)
			var arm_end := Vector2(px - side * lerpf(4.0, 22.0, depth), y_base - pole_h)
			draw_line(Vector2(px, y_base), top_pt, pole_color, pole_w)
			draw_line(top_pt, arm_end, pole_color, maxf(1.2, pole_w * 0.7))

			if lights_on:
				var glow_r: float = lerpf(3.0, 16.0, depth)
				draw_circle(arm_end, glow_r, Color(1.0, 0.85, 0.45, 0.18))
				draw_circle(arm_end, maxf(1.5, glow_r * 0.3), Color(1.0, 0.93, 0.72, 0.9))

	# 4. Líneas centrales amarillas
	var dash_count: int = 6
	for i in range(dash_count):
		var t: float = fmod((float(i) / float(dash_count)) + offset, 1.0)
		var t_next: float = clampf(t + 0.07, 0.0, 1.0)
		var y1: float = lerpf(horizon_y, h, t * t)
		var y2: float = lerpf(horizon_y, h, t_next * t_next)
		var width_line: float = lerpf(2.0, 9.0, t * t)
		draw_line(Vector2(w * 0.5, y1), Vector2(w * 0.5, y2), Color("#f59e0b"), width_line)

	# 5. Cabina: Tablero completo
	var bob: float = sin(bob_time) * (2.0 if is_speeding else 1.2) if is_moving else 0.0
	var dash_y: float = h * 0.72 + bob
	var dash_h: float = h - dash_y
	draw_rect(Rect2(0.0, dash_y, w, dash_h + 12.0), Color("#0f172a"))
	draw_line(Vector2(0.0, dash_y), Vector2(w, dash_y), Color("#334155"), 2.0)

	# 6. Clúster de relojes circulares (RPM + Velocímetro)
	var gauge_r: float = clampf(minf(w * 0.115, dash_h * 0.36), 28.0, 44.0)
	var gauge_y: float = dash_y + gauge_r + 12.0

	var rpm_center := Vector2(w * 0.17, gauge_y)
	var speed_center := Vector2(w * 0.44, gauge_y)

	var rpm_col: Color = Color("#ef4444") if _display_rpm >= 4.5 else Color("#f59e0b")
	_draw_gauge(rpm_center, gauge_r, _display_rpm, 6.0, rpm_col, "%.1f" % _display_rpm, "x1000 RPM", 0.78)

	var speed_col: Color = Color("#ef4444") if (is_speeding and is_moving) else Color("#38bdf8")
	_draw_gauge(speed_center, gauge_r, _display_speed, 100.0, speed_col, "%d" % int(round(_display_speed)), "km/h", 0.65)

	# 7. Panel derecho del tablero: Gasolina, Odómetro y Testigos (sin obstrucciones)
	var font: Font = ThemeDB.fallback_font
	var right_x: float = w * 0.62
	var right_w: float = w * 0.34
	var right_rect := Rect2(right_x, dash_y + 10.0, right_w, dash_h - 18.0)
	draw_rect(right_rect, Color("#020617"))
	draw_rect(right_rect, Color("#1e293b"), false, 1.5)

	var rx: float = right_rect.position.x + 10.0
	var ry: float = right_rect.position.y + 20.0
	var fuel_ratio: float = clampf(GameState.fuel_level / 100.0, 0.0, 1.0)
	var fuel_col: Color = Color("#22c55e")
	if fuel_ratio <= 0.25:
		fuel_col = Color("#ef4444")
	elif fuel_ratio <= 0.50:
		fuel_col = Color("#f59e0b")

	draw_string(font, Vector2(rx, ry), "GAS %d%%" % int(round(GameState.fuel_level)), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, fuel_col)
	var bar_w: float = right_rect.size.x - 20.0
	draw_rect(Rect2(rx, ry + 6.0, bar_w, 8.0), Color("#1e293b"))
	draw_rect(Rect2(rx, ry + 6.0, bar_w * fuel_ratio, 8.0), fuel_col)

	draw_string(font, Vector2(rx, ry + 32.0), "ODO %.1f km" % GameState.odometer_km, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("#cbd5e1"))

	if GameState.fuel_level <= 25.0:
		draw_string(font, Vector2(rx, ry + 50.0), "⚠ GAS BAJA", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#ef4444"))
	elif GameState.needs_maintenance:
		draw_string(font, Vector2(rx, ry + 50.0), "🔧 TALLER", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#f59e0b"))

	# 8. Volante compacto en el borde inferior (no tapa ningún reloj ni texto)
	var wheel_center := Vector2(w * 0.30, h + gauge_r * 0.75 + bob)
	var wheel_radius: float = minf(w, h) * 0.16
	draw_arc(wheel_center, wheel_radius, PI, TAU, 36, Color("#1e293b"), 11.0, true)
	draw_arc(wheel_center, wheel_radius, PI, TAU, 36, Color("#475569"), 2.5, true)

	# 9. Tensión psicológica progresiva (parpadeo rojo oscuro en bordes si hay Red Flags)
	var risk: float = GameState.get_active_order_risk_level()
	if risk >= 0.35:
		var pulse: float = (sin(tension_pulse_time) * 0.5 + 0.5) * risk
		var alpha: float = clampf(0.12 + pulse * 0.32, 0.0, 0.45)
		var border_col := Color(0.65, 0.04, 0.08, alpha)
		var border_w: float = 10.0 + risk * 8.0
		draw_rect(Rect2(0.0, 0.0, w, border_w), border_col)
		draw_rect(Rect2(0.0, h - border_w, w, border_w), border_col)
		draw_rect(Rect2(0.0, 0.0, border_w, h), border_col)
		draw_rect(Rect2(w - border_w, 0.0, border_w, h), border_col)
