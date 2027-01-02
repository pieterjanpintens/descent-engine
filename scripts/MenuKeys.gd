class_name MenuKeys
extends RefCounted

## Menu shortcuts with Ctrl (Cmd on a Mac), for PopupMenu.add_item()'s `accel`. Never instantiated.
##
## Do not use KEY_MASK_CMD_OR_CTRL there: a PopupMenu compares the accelerator as a number with the pressed key, whose Ctrl is
## KEY_MASK_CTRL, so such a shortcut is shown in the menu but never fires (all of them were dead from 2026-10-12 to 2027-01-02).

static func command(key: Key, shift: bool = false) -> Key:
	var mask: int = KEY_MASK_META if OS.get_name() == "macOS" else KEY_MASK_CTRL
	return (key | mask | (KEY_MASK_SHIFT if shift else 0)) as Key
