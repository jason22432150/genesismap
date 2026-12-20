extends RefCounted
## Presentation only: cap automatic canvas enlargement in roomy native modes.
## The OS window size, scene framebuffer, camera and saved game are separate.
const REFERENCE_PIXELS_PER_UNIT := 0.90
const HIGH_DPI_HEIGHT := 1152.0

static func factor_for(mode: int, pixels: Vector2i, base: Vector2i, original := 1.0, desktop_scale := 1.0) -> float:
	if mode not in [Window.MODE_MAXIMIZED, Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		return original
	if pixels.x <= 0 or pixels.y <= 0 or base.x <= 0 or base.y <= 0:
		return original
	# canvas_items/expand keeps the lower of both ratios. Derive it from
	# the unscaled design, not the current stretch (which already has our cap).
	var native_scale := minf(float(pixels.x) / base.x, float(pixels.y) / base.y) * original
	# Godot exposes reliable native backing scale on macOS. Else allow a
	# gentle extra gain on pixel-dense displays (never upscale a small mode).
	var dpi_allowance := clampf(desktop_scale, 1.0, 2.0) if desktop_scale > 1.0 else clampf(sqrt(float(pixels.y) / HIGH_DPI_HEIGHT), 1.0, 1.45)
	var cap := REFERENCE_PIXELS_PER_UNIT * dpi_allowance
	return original * minf(1.0, cap / native_scale)
