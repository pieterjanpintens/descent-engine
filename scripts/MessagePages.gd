class_name MessagePages
extends RefCounted

## Splits a long text into pages that each fit a small dialog (Show Message effect, PlayerDialog.ask_message()), so the table pages with
## Back / Next instead of scrolling. Pages break at sensible places only: between paragraphs (two or more newlines) first, else after a
## sentence (". ", "? ", "! ", also with a closing quote or bracket). A break inside a [Name]...[/Name] voice tag closes the tag at the end of
## the page and opens it again on the next, so the character keeps speaking. A piece that does not fit on its own gets a page by itself (it
## scrolls). Static and pure: `fits` decides.


## `fits(page) -> bool` says whether a page of raw text fits the dialog. Returns at least one page.
static func split(text: String, fits: Callable) -> Array[String]:
	var trimmed := text.strip_edges()
	if trimmed == "" or fits.call(trimmed):
		return [trimmed]
	var pieces := _pieces(trimmed)  # [{text, para}] - para: the piece starts a new paragraph
	var pages: Array[String] = []
	var page := ""
	var index := 0
	while index < pieces.size():
		var piece: Dictionary = pieces[index]
		var joined := _join(page, "\n\n" if piece.para else String(piece.sep), String(piece.text)) if page != "" else String(piece.text)
		if page != "" and piece.para:
			# a paragraph that does not fit the rest of this page but fits a page of its own starts the next page instead of being broken up
			var paragraph := _paragraph_at(pieces, index)
			if not fits.call(_join(page, "\n\n", paragraph)) and (fits.call(paragraph) or not fits.call(joined)):
				pages.append(page)
				page = ""
				continue
		if page == "" or fits.call(joined):
			page = joined
			index += 1
			continue
		pages.append(page)
		page = ""
	if page != "":
		pages.append(page)
	return pages


## a + sep + b; where a ends with [/Name] and b starts with [Name] (one speech cut in two) the tags in between are dropped again.
static func _join(a: String, sep: String, b: String) -> String:
	var close := RegEx.create_from_string("\\[/([^\\[\\]]+)\\]$")
	var found := close.search(a)
	if found != null and b.begins_with("[%s]" % found.get_string(1)):
		return a.substr(0, found.get_start()).strip_edges(false, true) + sep + b.substr(found.get_string(1).length() + 2).strip_edges(true, false)
	return a + sep + b


## The whole paragraph that starts with pieces[index].
static func _paragraph_at(pieces: Array, index: int) -> String:
	var text := String(pieces[index].text)
	var next := index + 1
	while next < pieces.size() and not pieces[next].para:
		text = _join(text, String(pieces[next].sep), String(pieces[next].text))
		next += 1
	return text


## The text cut at paragraph and sentence ends that lie outside voice tags.
static func _pieces(text: String) -> Array:
	var paragraph_break := RegEx.create_from_string("\\n\\s*\\n")
	var sentence_end := RegEx.create_from_string("[.!?]+[\"'\\)\\]”’]*\\s+")
	var voice := _voice_at(text)
	var names := _voice_names(text)
	var cuts: Array = []  # [position where the next piece starts, end of the previous piece, starts a paragraph]
	for found in paragraph_break.search_all(text):
		cuts.append([found.get_end(), found.get_start(), true])
	for found in sentence_end.search_all(text):
		var stop := found.get_end()
		var is_paragraph := false
		for cut in cuts:
			if cut[0] == stop or (stop > cut[1] and stop <= cut[0]):
				is_paragraph = true
		if not is_paragraph and stop < text.length():
			cuts.append([stop, stop, false])
	cuts.sort_custom(func(a, b): return a[0] < b[0])
	var pieces: Array = []  # {text, para, sep}: sep = what joined it to the piece before (a line break or a space)
	var start := 0
	var para := true
	var sep := " "
	for cut in cuts:
		var piece := _wrapped(text, voice, names, start, int(cut[1]))
		if piece != "":
			pieces.append({"text": piece, "para": para, "sep": sep})
			para = false
		var gap := text.substr(int(cut[1]) - 1, int(cut[0]) - int(cut[1]) + 1)
		sep = "\n" if gap.contains("\n") else " "
		start = cut[0]
		if cut[2]:
			para = true
	var last := _wrapped(text, voice, names, start, text.length())
	if last != "":
		pieces.append({"text": last, "para": para, "sep": sep})
	return pieces


## text[from, to) without the spaces around it, with the voice tag it lies in closed / opened where it was cut. A voice tag left over at the
## edge (a closing tag on its own line after the last sentence, an opening tag before a paragraph break) is dropped: the neighbouring piece
## already closes / opens the voice itself.
static func _wrapped(text: String, voice: Array, names: Dictionary, from: int, to: int) -> String:
	var leading_close := RegEx.create_from_string("^\\[/([^\\[\\]]+)\\]")
	var trailing_open := RegEx.create_from_string("\\[([^/\\[\\]][^\\[\\]]*)\\]$")
	var lead := from
	var tail := to - 1
	while true:
		while lead <= tail and text[lead] in " \t\n\r":
			lead += 1
		while tail >= lead and text[tail] in " \t\n\r":
			tail -= 1
		if lead > tail:
			return ""
		var rest := text.substr(lead, tail - lead + 1)
		var found := leading_close.search(rest)
		if found != null and names.has(found.get_string(1)):
			lead += found.get_end()
			continue
		found = trailing_open.search(rest)
		if found != null and names.has(found.get_string(1)):
			tail = lead + found.get_start() - 1
			continue
		break
	var piece := text.substr(lead, tail - lead + 1)
	var opening: String = voice[lead]
	var closing: String = voice[tail]
	if opening != "":
		piece = "[%s]%s" % [opening, piece]
	if closing != "":
		piece = "%s[/%s]" % [piece, closing]
	return piece


## The names that have a closing [/Name] tag in `text` (voice tags, not icon tags).
static func _voice_names(text: String) -> Dictionary:
	var names := {}
	for found in RegEx.create_from_string("\\[/([^\\[\\]]+)\\]").search_all(text):
		names[found.get_string(1)] = true
	return names


## For every position of `text` (and one past the end): the name of the [Name]...[/Name] voice tag it lies inside, "" outside one. A bracketed
## word without a closing tag (an icon tag like [success]) is not a voice tag; the tags themselves count as outside.
static func _voice_at(text: String) -> Array:
	var tag := RegEx.create_from_string("\\[(/?)([^\\[\\]]+)\\]")
	var closing := {}
	for found in tag.search_all(text):
		if found.get_string(1) == "/":
			closing[found.get_string(2)] = true
	var result: Array = []
	result.resize(text.length() + 1)
	result.fill("")
	var open_name := ""
	var open_at := -1
	for found in tag.search_all(text):
		var name := found.get_string(2)
		if found.get_string(1) == "":
			if open_name == "" and closing.has(name):
				open_name = name
				open_at = found.get_end()
		elif name == open_name:
			for i in range(open_at, found.get_start()):
				result[i] = open_name
			open_name = ""
	if open_name != "":
		for i in range(open_at, text.length() + 1):
			result[i] = open_name
	return result
