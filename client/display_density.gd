extends RefCounted
## Shared native UI coordinate policy. Display resolution and 3D device-pixel
## buffers stay independent; a resize changes available space, not widget scale.
static func configure(window: Window) -> void:
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	window.content_scale_factor = 1.0
