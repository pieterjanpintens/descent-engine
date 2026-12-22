class_name OverlordServer
extends Node

## The overlord's own screen: a tiny web server in the game, so the overlord opens a page on their phone (same Wi-Fi, nothing to install) and
## chooses a card where nobody else sees it. Only runs while a mission is played with Overlord.Mode.PLAYER.
##
## `GET /` = the page (data/overlord/page.html), `POST /join` {code} -> {token}, and with the token in the `X-Token` header `GET /state` and
## `POST /play` {card, target} (card "" = no card). The code is on the shared screen, so the FIRST phone that joins gets the seat and the code
## stops working; `new_code()` (Gear menu > Overlord phone) takes the seat away again. The seat is kept for as long as the app runs, so the
## same phone goes on in the next mission.

const PAGE := "res://data/overlord/page.html"
const FIRST_PORT := 8770
const PORTS := 10
const MAX_REQUEST := 8192
const MAX_CLIENTS := 16
const REQUEST_MSEC := 5000
const MAX_WRONG_CODES := 20

## A phone with the seat was heard from for the first time since this server started.
signal joined

static var _code := ""
static var _token := ""

var overlord: Overlord
var port := 0  ## 0 = not running
var _server := TCPServer.new()
var _clients: Array[Dictionary] = []  ## {peer, data, since}
var _heard := false
var _wrong := 0


func start() -> bool:
	if _code == "":
		new_code()
	for candidate in range(FIRST_PORT, FIRST_PORT + PORTS):
		if _server.listen(candidate) == OK:
			port = candidate
			return true
	push_warning("The overlord's page could not be opened: no free port")
	return false


func _exit_tree() -> void:
	_server.stop()


func code() -> String:
	return _code


## A phone has the seat (the code no longer works).
func is_taken() -> bool:
	return _token != ""


func is_joined() -> bool:
	return _heard


## A fresh code; the phone that had the seat is out.
func new_code() -> void:
	_code = "%04d" % (Crypto.new().generate_random_bytes(4).decode_u32(0) % 10000)
	_token = ""
	_heard = false
	_wrong = 0


## The addresses to type on the phone, the likeliest first (virtual network cards left out).
func addresses() -> Array[String]:
	var ranked: Array[Array] = []
	for card in IP.get_local_interfaces():
		var label := (str(card["friendly"]) + " " + str(card["name"])).to_lower()
		if ["vethernet", "wsl", "virtual", "vmware", "docker", "hyper-v", "vbox", "loopback", "tailscale", "vpn"].any(func(word: String) -> bool: return label.contains(word)):
			continue
		for address: String in card["addresses"]:
			var rank := 0 if address.begins_with("192.168.") else (1 if address.begins_with("10.") else (2 if address.begins_with("172.") else 9))
			if rank < 9 and address.split(".").size() == 4:
				ranked.append([rank, "http://%s:%d" % [address, port]])
	ranked.sort()
	var result: Array[String] = []
	for entry in ranked:
		result.append(entry[1])
	return result


func _process(_delta: float) -> void:
	if port == 0:
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if _clients.size() >= MAX_CLIENTS:
			peer.disconnect_from_host()
			continue
		_clients.append({"peer": peer, "data": PackedByteArray(), "since": Time.get_ticks_msec(), "answered": false})
	for client in _clients.duplicate():
		if not _serve(client):
			_clients.erase(client)


## One step for one connection; false = done with it.
func _serve(client: Dictionary) -> bool:
	var peer: StreamPeerTCP = client["peer"]
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or Time.get_ticks_msec() - int(client["since"]) > REQUEST_MSEC:
		peer.disconnect_from_host()
		return false
	if client["answered"]:
		return true  # the phone closes the connection once it has the answer (else the time limit does)
	var waiting := peer.get_available_bytes()
	if waiting <= 0:
		return true
	var chunk := peer.get_partial_data(mini(waiting, MAX_REQUEST))
	if chunk[0] != OK:
		return false
	var data: PackedByteArray = client["data"]
	data.append_array(chunk[1])
	client["data"] = data
	if data.size() > MAX_REQUEST:
		peer.disconnect_from_host()
		return false
	var request := parse(data)
	if request.is_empty():
		return true  # not complete yet
	var answer := handle(request)
	var body: PackedByteArray = answer["body"]
	var head := "HTTP/1.1 %d %s\r\nContent-Type: %s; charset=utf-8\r\nContent-Length: %d\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n" % [
		answer["status"], "OK" if answer["status"] == 200 else "Error", answer["type"], body.size()]
	peer.put_data(head.to_utf8_buffer() + body)
	client["answered"] = true
	return true


## A complete request as {method, path, token, body}, {} while it is still coming in.
static func parse(data: PackedByteArray) -> Dictionary:
	var end := -1
	for i in data.size() - 3:
		if data[i] == 13 and data[i + 1] == 10 and data[i + 2] == 13 and data[i + 3] == 10:
			end = i
			break
	if end < 0:
		return {}
	var lines := data.slice(0, end).get_string_from_ascii().split("\r\n")
	var first := lines[0].split(" ")
	var headers := {}
	for i in range(1, lines.size()):
		var colon := lines[i].find(":")
		if colon > 0:
			headers[lines[i].substr(0, colon).strip_edges().to_lower()] = lines[i].substr(colon + 1).strip_edges()
	var length := int(headers.get("content-length", "0"))
	if data.size() - (end + 4) < length:
		return {}
	return {"method": first[0], "path": (first[1] if first.size() > 1 else "/").get_slice("?", 0), "token": str(headers.get("x-token", "")),
		"body": data.slice(end + 4, end + 4 + maxi(length, 0)).get_string_from_utf8()}


## The answer to a request: {status, type, body}.
func handle(request: Dictionary) -> Dictionary:
	var route := "%s %s" % [request["method"], request["path"]]
	if route == "GET /":
		var page := FileAccess.get_file_as_string(PAGE).replace("/*TEXTS*/{}", JSON.stringify(_texts()).replace("<", "\\u003c"))
		return {"status": 200, "type": "text/html", "body": page.to_utf8_buffer()}
	if route == "POST /join":
		return _join(_json(request["body"]))
	if route != "GET /state" and route != "POST /play" and route != "POST /prepare":
		return _reply(404, {"error": "not found"})
	if _token == "" or request["token"] != _token:
		return _reply(401, {"error": "join"})
	if not _heard:
		_heard = true
		joined.emit()
	if route == "POST /play":
		var wish := _json(request["body"])
		var card := str(wish.get("card", ""))
		if card == "":
			overlord.pass_turn()
		elif not overlord.play(card, str(wish.get("target", ""))):
			return _reply(409, state())
	if route == "POST /prepare":
		var chosen: Variant = _json(request["body"]).get("cards", [])
		if not overlord.prepare(chosen if chosen is Array else []):
			return _reply(409, state())
	return _reply(200, state())


func _join(wish: Dictionary) -> Dictionary:
	if _token != "":
		return _reply(403, {"error": "taken"})
	if str(wish.get("code", "")).strip_edges() != _code:
		_wrong += 1
		if _wrong >= MAX_WRONG_CODES:
			new_code()
		return _reply(403, {"error": "code"})
	_token = Crypto.new().generate_random_bytes(16).hex_encode()
	return _reply(200, {"token": _token})


## Everything the page shows.
func state() -> Dictionary:
	var cards: Array[Dictionary] = []
	for id in (overlord.pool if overlord.preparing else overlord.deck):
		var problem := "" if overlord.preparing else overlord.problem(id)
		var info := overlord.info(id)
		var moment := Overlord.moment_text(int(info["moment"]))
		var own := overlord.own_card(id)
		if own != null and own.leader != "":
			moment = "%s - %s" % [own.leader, moment]
		cards.append({"id": id, "name": overlord.name_of(id), "text": _plain(overlord.text_of(id)), "moment": moment, "type": Overlord.type_names(info["types"]), "cost": int(info["cost"]),
			"rank": "unique" if (info["types"] as Array).has(Overlord.CardType.UNIQUE) else ("elite" if (info["types"] as Array).has(Overlord.CardType.ELITE) else ""),
			"in_hand": overlord.hand.has(id), "problem": problem, "needs_target": str(info["target"]) != "",
			"targets": overlord.targets(id) if overlord.turn_open and problem == "" else []})
	var monsters: Array[Dictionary] = []
	for monster in overlord.runtime.monsters:
		monsters.append({"name": monster.display_name(), "chip": MonsterChip.color(monster.chip).to_html(false), "hp": monster.hitpoints, "max": monster.max_hitpoints})
	return {"preparing": overlord.preparing, "xp": overlord.xp, "limit": Overlord.HAND_SIZE, "least": overlord.least_cards() if overlord.preparing else 0,
		"round": int(overlord.runtime.get_variable("round_number")), "open": overlord.turn_open, "regrouped": overlord.regrouped,
		"extra": "" if overlord.extra_type == Overlord.NO_EXTRA else (tr("any") if overlord.extra_type == Overlord.ANY_TYPE else Overlord.type_name(overlord.extra_type)),
		"face_down": overlord.name_of(overlord.face_down) if overlord.face_down != "" else "", "cards": cards, "monsters": monsters}


## A mission card's text without tags; its hero is not chosen yet.
func _plain(text: String) -> String:
	return NarrationMarkup.plain(text.replace("[/active_hero]", "").replace("[active_hero]", tr("the chosen hero")), [])


func _reply(status: int, content: Dictionary) -> Dictionary:
	return {"status": status, "type": "application/json", "body": JSON.stringify(content).to_utf8_buffer()}


static func _json(text: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(text) == OK and parser.data is Dictionary:
		return parser.data
	return {}


## The page's own words, in the language of the game.
func _texts() -> Dictionary:
	return {
		"title": tr("Overlord"),
		"enter_code": tr("Enter the code on the game's screen"),
		"join": tr("Join"),
		"wrong_code": tr("That is not the code."),
		"taken": tr("Another phone is already the overlord. In the game: Gear menu > Overlord phone gives a new code."),
		"offline": tr("Waiting for the game..."),
		"round": tr("Round"),
		"prepare": tr("Choose your cards for this mission. Regroup is always in your hand and costs nothing."),
		"unique": tr("At most one Unique card."),
		"cards": tr("Cards"),
		"ready": tr("Ready"),
		"your_turn": tr("Play one card before the heroes move."),
		"again": tr("All cards are back. You may play another card at once."),
		"extra": tr("You may play an extra card now. It is turned over at once. Kind:"),
		"heroes": tr("The heroes are playing."),
		"face_down": tr("Face down:"),
		"choose": tr("Choose:"),
		"play": tr("Play face down"),
		"no_card": tr("No card this round"),
		"monsters": tr("Monsters on the board"),
	}
