class_name PictureDialog
extends FileDialog

## The "choose a picture" dialog of the editors: a file dialog with, under the files, small pictures of what was chosen before (in any of
## them, also in earlier sessions) - one click takes that picture again. It opens in the folder used last, and the dialog's own Recent
## folders and Favorites (at first Downloads, Pictures, Desktop, Documents) are kept between sessions too (Godot forgets them when the app closes). Listen to file_selected as usual.

const STORE_PATH := "user://configuration/recent-pictures.cfg"
const THUMBNAIL_FOLDER := "user://configuration/recent_pictures"
const MAX_PICTURES := 16
const MAX_FOLDERS := 12
const THUMBNAIL_SIZE := Vector2i(96, 72)

static var _pictures := PackedStringArray()  ## newest first
static var _loaded := false

var _box: VBoxContainer
var _strip: HBoxContainer


static func create(dialog_title: String, on_selected: Callable) -> PictureDialog:
	var dialog := PictureDialog.new()
	dialog.mode_overrides_title = false  # else the title becomes "Open a File"
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.title = dialog_title
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Images"])
	dialog.file_selected.connect(PictureDialog.remember)
	dialog.file_selected.connect(on_selected)
	return dialog


func _ready() -> void:
	_box = VBoxContainer.new()
	var label := Label.new()
	label.text = "Used before:"
	_box.add_child(label)
	var scroll := ScrollContainer.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = THUMBNAIL_SIZE.y + 24
	_box.add_child(scroll)
	_strip = HBoxContainer.new()
	scroll.add_child(_strip)
	get_vbox().add_child(_box)
	about_to_popup.connect(_on_about_to_popup)
	visibility_changed.connect(func():
		if not visible:
			_save_store())  # favorites may have been added or removed


func _on_about_to_popup() -> void:
	_load_store()
	for child in _strip.get_children():
		_strip.remove_child(child)
		child.queue_free()
	for path in _pictures:
		if FileAccess.file_exists(path):  # a picture that was moved or deleted is left out
			_strip.add_child(_picture_button(path))
	_box.visible = _strip.get_child_count() > 0
	if _strip.get_child_count() > 0:
		current_dir = (_strip.get_child(0) as Button).get_meta("path").get_base_dir()


func _picture_button(path: String) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(THUMBNAIL_SIZE) + Vector2(8, 8)
	button.tooltip_text = path
	button.set_meta("path", path)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var image: Image = null
	if FileAccess.file_exists(_thumbnail_path(path)):
		image = Effect.decode_picture(FileAccess.get_file_as_bytes(_thumbnail_path(path)))
	if image != null:
		button.icon = ImageTexture.create_from_image(image)
	else:
		button.text = path.get_file()
		button.clip_text = true
	button.pressed.connect(func():
		hide()
		file_selected.emit(path))
	return button


func open() -> void:
	popup_centered_ratio(0.9)


## Puts `path` first in the pictures used before.
static func remember(path: String) -> void:
	_load_store()
	var index := _pictures.find(path)
	if index >= 0:
		_pictures.remove_at(index)
	var image := Image.load_from_file(path)
	if image != null and not image.is_empty():
		_pictures.insert(0, path)
		var factor := minf(float(THUMBNAIL_SIZE.x) / image.get_width(), float(THUMBNAIL_SIZE.y) / image.get_height())
		image.resize(maxi(1, roundi(image.get_width() * factor)), maxi(1, roundi(image.get_height() * factor)), Image.INTERPOLATE_LANCZOS)
		DirAccess.make_dir_recursive_absolute(THUMBNAIL_FOLDER)
		image.save_png(_thumbnail_path(path))
	while _pictures.size() > MAX_PICTURES:
		DirAccess.remove_absolute(_thumbnail_path(_pictures[-1]))
		_pictures.remove_at(_pictures.size() - 1)
	# the picture's folder joins the dialog's own Recent folders
	var folders := FileDialog.get_recent_list()
	var folder := path.get_base_dir()
	if not folder.ends_with("/"):
		folder += "/"
	var known := folders.find(folder)
	if known >= 0:
		folders.remove_at(known)
	folders.insert(0, folder)
	FileDialog.set_recent_list(folders.slice(0, MAX_FOLDERS))
	_save_store()


static func _save_store() -> void:
	if not _loaded:
		return
	var config := ConfigFile.new()
	config.set_value("recent", "pictures", _pictures)
	config.set_value("recent", "folders", FileDialog.get_recent_list())
	config.set_value("recent", "favorites", FileDialog.get_favorite_list())
	DirAccess.make_dir_recursive_absolute(STORE_PATH.get_base_dir())
	config.save(STORE_PATH)


## What the favorites start with when there are none: Downloads, Pictures, Desktop and Documents of this computer.
static func _default_favorites() -> PackedStringArray:
	var result := PackedStringArray()
	for place: OS.SystemDir in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_PICTURES, OS.SYSTEM_DIR_DESKTOP, OS.SYSTEM_DIR_DOCUMENTS]:
		var folder := OS.get_system_dir(place).replace("\\", "/").trim_suffix("/") + "/"
		if folder != "/" and DirAccess.dir_exists_absolute(folder) and not result.has(folder):
			result.append(folder)
	return result


static func _load_store() -> void:
	if _loaded:
		return
	_loaded = true
	var config := ConfigFile.new()
	config.load(STORE_PATH)  # a missing file is just an empty store
	var favorites := FileDialog.get_favorite_list()
	for folder: String in config.get_value("recent", "favorites", PackedStringArray()):
		if not favorites.has(folder):
			favorites.append(folder)
	FileDialog.set_favorite_list(favorites if not favorites.is_empty() else _default_favorites())
	_pictures = PackedStringArray(config.get_value("recent", "pictures", PackedStringArray()))
	var folders := FileDialog.get_recent_list()
	for folder: String in config.get_value("recent", "folders", PackedStringArray()):
		if not folders.has(folder) and DirAccess.dir_exists_absolute(folder):
			folders.append(folder)
	FileDialog.set_recent_list(folders)


static func _thumbnail_path(path: String) -> String:
	return "%s/%s.png" % [THUMBNAIL_FOLDER, path.md5_text()]
