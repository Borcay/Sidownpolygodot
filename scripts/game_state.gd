extends RefCounted
## Motor de reglas de Sidownpoly (port de game.js). Solo maneja datos, no dibuja nada.
## Todo el estado vive en `s` (un Dictionary) para poder enviarlo por red más adelante.
## Los jugadores se identifican por su índice (0, 1, 2...). act() devuelve "" si salió bien o el texto del error.

const PALETTE: Array = ["#c0da5a", "#ffc73f", "#ff843f", "#c34848", "#5a99da", "#7fe7f5", "#009688", "#74e064", "#9a6e5e", "#c63fa2", "#fc7ba1", "#7f5ada"]
const CARDS: Dictionary = {
	"treasure": [
		{"t": "Herencia: recibes $100", "k": "money", "v": 100},
		{"t": "Error del banco a tu favor: +$200", "k": "money", "v": 200},
		{"t": "Pagas $50 al médico", "k": "money", "v": -50},
		{"t": "Avanza hasta START", "k": "to", "v": 0},
		{"t": "Vas directo a prisión", "k": "jail", "v": 0},
		{"t": "Cumpleaños: cada jugador te da $20", "k": "collect", "v": 20},
		{"t": "Pagas $100 de seguro", "k": "money", "v": -100},
		{"t": "Vendes entradas: +$50", "k": "money", "v": 50},
	],
	"surprise": [
		{"t": "Viaja a Paris", "k": "to", "v": 29},
		{"t": "Viaja a Tel Aviv", "k": "to", "v": 6},
		{"t": "Retrocede 3 casillas", "k": "back", "v": 3},
		{"t": "Multa de velocidad: -$150", "k": "money", "v": -150},
		{"t": "Ganas un concurso: +$150", "k": "money", "v": 150},
		{"t": "Vas directo a prisión", "k": "jail", "v": 0},
		{"t": "Pagas $25 a cada jugador", "k": "pay", "v": 25},
		{"t": "Avanza al aeropuerto más cercano", "k": "airport", "v": 0},
	],
}

var board: Dictionary
var squares: Array
var cfg: Dictionary
var s: Dictionary = {}
var decks: Dictionary = {}
var debug_allowed: bool = false   # lo activa la interfaz (solo anfitrión / modo local)
var rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init(board_data: Dictionary) -> void:
	board = board_data
	squares = board["squares"]
	cfg = board["settings"]
	rng.randomize()
	var props: Dictionary = {}
	for sq in squares:
		if sq["type"] in ["property", "airport", "utility"]:
			props[int(sq["i"])] = {"owner": -1, "houses": 0, "mortgaged": false}
	s = {
		"phase": "lobby", "players": [], "turn": 0, "dice": [1, 1], "roll_seq": 0, "can_roll": false,
		"doubles": 0, "props": props, "pending_buy": {}, "debt": {}, "winner": -1, "log": [],
		"moves": [], "events": [], "ev_seq": 0, "roll_anim": 1, "trades": [], "trade_seq": 0,
		"last_card": {}, "card_seq": 0, "infinite": {}, "forced_dice": [], "round": 0, "history": [], "pot": 0, "auction": {}, "auction_seq": 0,
		"rules": {"double_rent_fullset": false, "vacation_cash": true, "auction": false, "auction_time": 60, "no_rent_in_jail": true, "mortgage": false, "even_build": true, "start_cash": 1500, "random_order": true},
	}


# ---------- utilidades ----------
func _log(m: String, pid: int = -2) -> void:
	var who: int = pid
	if who == -2:
		who = int(s["turn"]) if s["players"].size() > 0 else -1
	s["log"].append({"t": m, "p": who})
	if s["log"].size() > 60:
		s["log"].pop_front()


func _ev(type: String, pid: int) -> void:
	s["ev_seq"] += 1
	s["events"].append({"seq": s["ev_seq"], "type": type, "pid": pid})
	if s["events"].size() > 12:
		s["events"].pop_front()


func cur() -> Dictionary:
	return s["players"][s["turn"]]


func _my_turn(pid: int) -> bool:
	return s["phase"] == "play" and cur()["id"] == pid


func group_squares(i: int) -> Array:
	var res: Array = []
	var g: String = str(squares[i].get("group", ""))
	if g == "":
		return res
	for sq in squares:
		if str(sq.get("group", "")) == g:
			res.append(int(sq["i"]))
	return res


func owns_group(o: int, i: int) -> bool:
	for k in group_squares(i):
		if s["props"][k]["owner"] != o:
			return false
	return true


func _count(o: int, type: String) -> int:
	var n: int = 0
	for sq in squares:
		if sq["type"] == type and s["props"][int(sq["i"])]["owner"] == o:
			n += 1
	return n


func rent_of(idx: int) -> int:
	var sq: Dictionary = squares[idx]
	var pr: Dictionary = s["props"][idx]
	var o: int = pr["owner"]
	if sq["type"] == "airport":
		return int(cfg["airportRent"][_count(o, "airport") - 1])
	if sq["type"] == "utility":
		return (int(s["dice"][0]) + int(s["dice"][1])) * int(cfg["utilityMult"][_count(o, "utility") - 1])
	var r: int = int(sq["rent"][pr["houses"]])
	if s["rules"]["double_rent_fullset"] and pr["houses"] == 0 and owns_group(o, idx):
		r *= 2
	return r


func add_player(player_name: String, steam_id: String = "") -> int:
	if s["phase"] != "lobby" or s["players"].size() >= 8:
		return -1
	var n: int = s["players"].size()
	s["players"].append({
		"id": n, "name": player_name.left(14), "color": _free_color(), "cash": int(cfg["startCash"]),
		"pos": 0, "in_jail": false, "jail_turns": 0, "bankrupt": false, "steam_id": steam_id, "host": s["players"].is_empty(),
	})
	return n


# ---------- efectos del juego ----------
func _charge(p: Dictionary, amount: int, to: int) -> void:
	if not s["debt"].is_empty() and s["debt"]["pid"] == p["id"]:
		s["debt"]["amount"] += amount
		return
	if p["cash"] >= amount:
		p["cash"] -= amount
		if to >= 0:
			s["players"][to]["cash"] += amount
		else:
			_to_pot(amount)
	else:
		s["debt"] = {"pid": p["id"], "amount": amount, "to": to}
		_log("%s debe $%d. Debe vender/hipotecar o declararse en bancarrota" % [p["name"], amount])


func _jail(p: Dictionary) -> void:
	s["moves"].append({"pid": p["id"], "from": p["pos"], "to": int(cfg["jailPos"]), "steps": 0, "jail": true})
	p["pos"] = int(cfg["jailPos"])
	p["in_jail"] = true
	p["jail_turns"] = 0
	s["can_roll"] = false
	s["doubles"] = 0
	_ev("jail", p["id"])
	_log("%s va a prisión" % p["name"])


func _move(p: Dictionary, steps: int) -> void:
	var from: int = p["pos"]
	var to: int = posmod(from + steps, 40)
	if steps > 0 and to < from:
		p["cash"] += int(cfg["salary"])
		_log("%s cobra $%d por pasar por START" % [p["name"], int(cfg["salary"])])
		_ev("salary", p["id"])
	p["pos"] = to
	s["moves"].append({"pid": p["id"], "from": from, "to": to, "steps": steps})
	_land(p)


func _go_to(p: Dictionary, target: int) -> void:
	var steps: int = posmod(target - int(p["pos"]), 40)
	if steps != 0:
		_move(p, steps)


func _land(p: Dictionary) -> void:
	var sq: Dictionary = squares[p["pos"]]
	var t: String = sq["type"]
	_log("%s cae en %s" % [p["name"], sq["name"]])
	if t == "property" or t == "airport" or t == "utility":
		var pr: Dictionary = s["props"][p["pos"]]
		if pr["owner"] == -1:
			if p["cash"] >= int(sq["price"]):
				s["pending_buy"] = {"pid": p["id"], "idx": p["pos"]}
			else:
				_log("%s no tiene dinero para comprarla" % p["name"])
				if s["rules"]["auction"]:
					_start_auction(int(p["pos"]), int(p["id"]))
		elif pr["owner"] != p["id"] and not pr["mortgaged"]:
			if s["rules"]["no_rent_in_jail"] and s["players"][pr["owner"]]["in_jail"]:
				_log("El dueño está en prisión: no se cobra renta")
				return
			var r: int = rent_of(p["pos"])
			_log("%s paga $%d de renta a %s" % [p["name"], r, s["players"][pr["owner"]]["name"]])
			_ev("rent", p["id"])
			_charge(p, r, pr["owner"])
	elif t == "tax":
		var amount: int = 0
		if sq.has("percent"):
			amount = int(floor(float(p["cash"]) * float(sq["percent"]) / 100.0))
		else:
			amount = int(sq["amount"])
		_log("%s paga $%d de impuesto" % [p["name"], amount])
		_ev("tax", p["id"])
		_charge(p, amount, -1)
	elif t == "treasure" or t == "surprise":
		_draw_card(p, t)
	elif t == "gotojail":
		_jail(p)
	elif t == "vacation":
		if s["rules"]["vacation_cash"] and int(s["pot"]) > 0:
			_log("%s se lleva $%d de las vacaciones" % [p["name"], int(s["pot"])])
			p["cash"] += int(s["pot"])
			s["pot"] = 0
			_ev("salary", p["id"])


func _draw_card(p: Dictionary, kind: String) -> void:
	var d: Dictionary = decks[kind]
	var list: Array = d["l"]
	var c: Dictionary = list[int(d["i"]) % list.size()]
	d["i"] += 1
	_log("Carta: %s" % c["t"])
	s["card_seq"] += 1
	s["last_card"] = {"seq": s["card_seq"], "pid": p["id"], "kind": kind, "text": c["t"]}
	var others: Array = []
	for o in s["players"]:
		if o["id"] != p["id"] and not o["bankrupt"]:
			others.append(o)
	var v: int = int(c["v"])
	match c["k"]:
		"money":
			if v > 0:
				p["cash"] += v
			else:
				_charge(p, -v, -1)
		"to":
			_go_to(p, v)
		"back":
			_move(p, -v)
		"airport":
			var target: int = 5
			for ap in [5, 15, 25, 35]:
				if ap > p["pos"]:
					target = ap
					break
			_go_to(p, target)
		"jail":
			_jail(p)
		"collect":
			for o in others:
				var amt: int = mini(int(o["cash"]), v)
				o["cash"] -= amt
				p["cash"] += amt
		"pay":
			for o in others:
				var amt2: int = mini(int(p["cash"]), v)
				p["cash"] -= amt2
				o["cash"] += amt2


func _next_turn() -> void:
	s["doubles"] = 0
	var old_turn: int = int(s["turn"])
	var n: int = s["players"].size()
	while true:
		s["turn"] = (int(s["turn"]) + 1) % n
		if not s["players"][s["turn"]]["bankrupt"]:
			break
	if int(s["turn"]) <= old_turn:
		s["round"] += 1
		_snapshot()
	s["can_roll"] = true
	_log("— Turno de %s —" % s["players"][s["turn"]]["name"])


# ---------- acciones (lo único que debe llamar la interfaz o la red) ----------
func act(pid: int, a: Dictionary) -> String:
	_top_up()
	var r: String = _act(pid, a)
	_top_up()
	_auto_settle()
	return r


func _top_up() -> void:
	for pid in s["infinite"]:
		if int(pid) < s["players"].size() and s["players"][pid]["cash"] < 100000:
			s["players"][pid]["cash"] = 100000


func _act(pid: int, a: Dictionary) -> String:
	var t: String = str(a.get("type", ""))
	if t != "start" and t != "restart" and t != "set_rule" and t != "set_color" and s["phase"] != "play":
		return "La partida no está en curso"
	match t:
		"start": return _start(pid)
		"restart": return _restart(pid)
		"set_rule": return _set_rule(pid, a)
		"set_color": return _set_color(pid, a)
		"sell_property": return _sell_property(pid, a)
		"trade_counter": return _trade_counter(pid, a)
		"auction_timeout": return _auction_timeout()
		"auction_bid": return _auction_bid(pid, a)
		"auction_pass": return _auction_pass(pid)
		"roll": return _roll(pid)
		"buy": return _buy(pid)
		"decline": return _decline(pid)
		"pay_jail": return _pay_jail(pid)
		"end_turn": return _end_turn(pid)
		"pay_debt": return _pay_debt(pid)
		"bankrupt": return _bankrupt(pid)
		"build": return _build(pid, a)
		"sell_house": return _sell_house(pid, a)
		"mortgage": return _mortgage(pid, a)
		"unmortgage": return _unmortgage(pid, a)
		"trade_offer": return _trade_offer(pid, a)
		"trade_accept": return _trade_accept(pid, a)
		"trade_reject": return _trade_reject(pid, a)
		"debug_money", "debug_infinite", "debug_buy_all", "debug_dice": return _debug(t, pid, a)
	return "Acción inválida"


func _start(pid: int) -> String:
	if s["phase"] != "lobby" or not _is_host(pid):
		return "Solo el anfitrión puede iniciar"
	if s["players"].size() < 2:
		return "Mínimo 2 jugadores"
	for p in s["players"]:
		p["cash"] = int(s["rules"]["start_cash"])
	if s["rules"]["random_order"]:
		var arr: Array = s["players"].duplicate()
		arr.shuffle()
		for k in arr.size():
			arr[k]["id"] = k
		s["players"] = arr
	for kind in ["treasure", "surprise"]:
		var l: Array = CARDS[kind].duplicate(true)
		l.shuffle()
		decks[kind] = {"l": l, "i": 0}
	s["phase"] = "play"
	s["turn"] = 0
	s["can_roll"] = true
	s["round"] = 0
	s["history"] = []
	_snapshot()
	_log("¡Comienza la partida! Turno de %s" % cur()["name"])
	return ""


func _roll(pid: int) -> String:
	if not _my_turn(pid):
		return "No es tu turno"
	if not s["can_roll"]:
		return "Ya tiraste"
	if not s["debt"].is_empty() or not s["pending_buy"].is_empty() or not s["auction"].is_empty():
		return "Resuelve lo pendiente"
	var p: Dictionary = cur()
	var d1: int = rng.randi_range(1, 6)
	var d2: int = rng.randi_range(1, 6)
	if s["forced_dice"].size() == 2:
		d1 = int(s["forced_dice"][0])
		d2 = int(s["forced_dice"][1])
		s["forced_dice"] = []
	var dbl: bool = d1 == d2
	var total: int = d1 + d2
	s["dice"] = [d1, d2]
	s["roll_seq"] += 1
	s["moves"] = []
	s["roll_anim"] = rng.randi_range(1, 10)
	if p["in_jail"]:
		if dbl:
			p["in_jail"] = false
			p["jail_turns"] = 0
			s["can_roll"] = false
			_log("%s sale de prisión con dobles" % p["name"])
			_ev("jail_out", p["id"])
			_move(p, total)
		else:
			p["jail_turns"] += 1
			if p["jail_turns"] >= int(cfg["maxJailTurns"]):
				p["in_jail"] = false
				p["jail_turns"] = 0
				s["can_roll"] = false
				_log("%s paga $%d y sale de prisión, pero no avanza" % [p["name"], int(cfg["jailFine"])])
				_ev("jail_out", p["id"])
				s["moves"].append({"pid": p["id"], "from": int(cfg["jailPos"]), "to": int(cfg["jailPos"]), "steps": 0, "lift": true})
				_charge(p, int(cfg["jailFine"]), -1)
			else:
				s["can_roll"] = false
				_log("%s no sacó dobles (%d/%d)" % [p["name"], p["jail_turns"], int(cfg["maxJailTurns"])])
		return ""
	if dbl:
		s["doubles"] += 1
		if s["doubles"] >= 3:
			_log("%s sacó 3 dobles seguidos" % p["name"])
			_jail(p)
			return ""
		_log("%s sacó dobles" % p["name"])
	s["can_roll"] = dbl
	_move(p, total)
	return ""


func _buy(pid: int) -> String:
	var b: Dictionary = s["pending_buy"]
	if b.is_empty() or b["pid"] != pid:
		return "Nada que comprar"
	var sq: Dictionary = squares[int(b["idx"])]
	var p: Dictionary = s["players"][pid]
	if p["cash"] < int(sq["price"]):
		return "Dinero insuficiente"
	p["cash"] -= int(sq["price"])
	s["props"][int(b["idx"])]["owner"] = pid
	s["pending_buy"] = {}
	_log("%s compra %s por $%d" % [p["name"], sq["name"], int(sq["price"])])
	_ev("buy", pid)
	return ""


func _decline(pid: int) -> String:
	var b: Dictionary = s["pending_buy"]
	if b.is_empty() or b["pid"] != pid:
		return "Nada que rechazar"
	s["pending_buy"] = {}
	if s["rules"]["auction"]:
		_start_auction(int(b["idx"]), pid)
	return ""


func _pay_jail(pid: int) -> String:
	var p: Dictionary = s["players"][pid]
	if not _my_turn(pid) or not p["in_jail"] or not s["can_roll"]:
		return "No puedes"
	if p["cash"] < int(cfg["jailFine"]):
		return "Dinero insuficiente"
	p["cash"] -= int(cfg["jailFine"])
	p["in_jail"] = false
	p["jail_turns"] = 0
	_to_pot(int(cfg["jailFine"]))
	_log("%s paga $%d para salir" % [p["name"], int(cfg["jailFine"])])
	_ev("jail_out", pid)
	return ""


func _end_turn(pid: int) -> String:
	if not _my_turn(pid):
		return "No es tu turno"
	if s["can_roll"]:
		return "Aún debes tirar"
	if not s["pending_buy"].is_empty() or not s["debt"].is_empty() or not s["auction"].is_empty():
		return "Resuelve lo pendiente"
	_next_turn()
	return ""


func _pay_debt(pid: int) -> String:
	var d: Dictionary = s["debt"]
	if d.is_empty() or d["pid"] != pid:
		return "No tienes deudas"
	var p: Dictionary = s["players"][pid]
	if p["cash"] < int(d["amount"]):
		return "Aún no te alcanza: vende o hipoteca"
	p["cash"] -= int(d["amount"])
	if d["to"] >= 0:
		s["players"][d["to"]]["cash"] += int(d["amount"])
	else:
		_to_pot(int(d["amount"]))
	s["debt"] = {}
	return ""


func _bankrupt(pid: int) -> String:
	var p: Dictionary = s["players"][pid]
	if p["bankrupt"]:
		return "No puedes"
	var creditor: int = -1
	if not s["debt"].is_empty() and s["debt"]["pid"] == pid:
		creditor = int(s["debt"]["to"])
	for i in s["props"]:
		var pr: Dictionary = s["props"][i]
		if pr["owner"] != pid:
			continue
		pr["houses"] = 0
		if creditor >= 0:
			pr["owner"] = creditor
		else:
			pr["owner"] = -1
			pr["mortgaged"] = false
	if creditor >= 0:
		s["players"][creditor]["cash"] += int(p["cash"])
	p["cash"] = 0
	p["bankrupt"] = true
	var keep: Array = []
	for t in s["trades"]:
		if t["from"] != pid and t["to"] != pid:
			keep.append(t)
	s["trades"] = keep
	if not s["auction"].is_empty():
		_auction_drop(pid)
	if not s["debt"].is_empty() and s["debt"]["pid"] == pid:
		s["debt"] = {}
	if not s["pending_buy"].is_empty() and s["pending_buy"]["pid"] == pid:
		s["pending_buy"] = {}
	_ev("bankrupt", pid)
	_log("%s se declara en bancarrota" % p["name"])
	var alive: Array = []
	for o in s["players"]:
		if not o["bankrupt"]:
			alive.append(o)
	if alive.size() == 1:
		s["phase"] = "ended"
		s["winner"] = alive[0]["id"]
		_snapshot(int(s["round"]) + 1)
		s["auction"] = {}
		_ev("win", alive[0]["id"])
		_log("¡%s gana!" % alive[0]["name"])
	elif cur()["id"] == pid:
		_next_turn()
	return ""


func _owned(pid: int, a: Dictionary) -> int:
	var idx: int = int(a.get("idx", -1))
	if s["props"].has(idx) and s["props"][idx]["owner"] == pid:
		return idx
	return -1


func _build(pid: int, a: Dictionary) -> String:
	var idx: int = _owned(pid, a)
	if idx < 0 or squares[idx]["type"] != "property":
		return "No puedes construir ahí"
	if not owns_group(pid, idx):
		return "Necesitas todo el grupo de color"
	var levels: Array = []
	for k in group_squares(idx):
		if s["props"][k]["mortgaged"]:
			return "Hay una propiedad hipotecada en el grupo"
		levels.append(s["props"][k]["houses"])
	var pr: Dictionary = s["props"][idx]
	if pr["houses"] >= 5:
		return "Máximo nivel"
	if s["rules"]["even_build"] and pr["houses"] > levels.min():
		return "Construye parejo en el grupo"
	var p: Dictionary = s["players"][pid]
	var cost: int = int(squares[idx]["houseCost"])
	if p["cash"] < cost:
		return "Dinero insuficiente"
	p["cash"] -= cost
	pr["houses"] += 1
	_log("%s construye en %s (nivel %d)" % [p["name"], squares[idx]["name"], pr["houses"]])
	_ev("build", pid)
	return ""


func _sell_house(pid: int, a: Dictionary) -> String:
	var idx: int = _owned(pid, a)
	if idx < 0 or s["props"][idx]["houses"] <= 0:
		return "No hay casas"
	var levels: Array = []
	for k in group_squares(idx):
		levels.append(s["props"][k]["houses"])
	if s["rules"]["even_build"] and s["props"][idx]["houses"] < levels.max():
		return "Vende parejo en el grupo"
	s["players"][pid]["cash"] += int(squares[idx]["houseCost"]) / 2
	s["props"][idx]["houses"] -= 1
	_ev("sell_house", pid)
	return ""


func _mortgage(pid: int, a: Dictionary) -> String:
	if not s["rules"]["mortgage"]:
		return "La hipoteca está desactivada en esta partida"
	var idx: int = _owned(pid, a)
	if idx < 0 or s["props"][idx]["mortgaged"]:
		return "No puedes"
	for k in group_squares(idx):
		if s["props"][k]["houses"] > 0:
			return "Vende primero las casas del grupo"
	s["players"][pid]["cash"] += int(squares[idx]["price"]) / 2
	s["props"][idx]["mortgaged"] = true
	_ev("mortgage", pid)
	return ""


func _unmortgage(pid: int, a: Dictionary) -> String:
	if not s["rules"]["mortgage"]:
		return "La hipoteca está desactivada en esta partida"
	var idx: int = _owned(pid, a)
	if idx < 0 or not s["props"][idx]["mortgaged"]:
		return "No está hipotecada"
	var cost: int = int(ceil(float(squares[idx]["price"]) / 2.0 * 1.1))
	if s["players"][pid]["cash"] < cost:
		return "Necesitas $%d" % cost
	s["players"][pid]["cash"] -= cost
	s["props"][idx]["mortgaged"] = false
	return ""


# ---------- tratos ----------
func _clean_side(x: Variant) -> Dictionary:
	var res: Dictionary = {"cash": 0, "props": []}
	if x is Dictionary:
		res["cash"] = maxi(0, int(x.get("cash", 0)))
		var seen: Dictionary = {}
		for i in x.get("props", []):
			if not seen.has(int(i)) and seen.size() < 30:
				seen[int(i)] = true
				res["props"].append(int(i))
	return res


func trade_error(t: Dictionary) -> String:
	var a: Dictionary = s["players"][t["from"]]
	var b: Dictionary = s["players"][t["to"]]
	if a["bankrupt"] or b["bankrupt"]:
		return "Jugador no disponible"
	if t["give"]["cash"] == 0 and t["get"]["cash"] == 0 and t["give"]["props"].is_empty() and t["get"]["props"].is_empty():
		return "La oferta está vacía"
	if a["cash"] < t["give"]["cash"]:
		return "%s no tiene $%d" % [a["name"], t["give"]["cash"]]
	if b["cash"] < t["get"]["cash"]:
		return "%s no tiene $%d" % [b["name"], t["get"]["cash"]]
	var checks: Array = [[t["from"], t["give"]["props"]], [t["to"], t["get"]["props"]]]
	for c in checks:
		for i in c[1]:
			if not s["props"].has(i) or s["props"][i]["owner"] != c[0]:
				return "Propiedad inválida"
			for k in group_squares(i):
				if s["props"][k]["houses"] > 0:
					return "Vende las casas de %s antes de tradearla" % squares[i]["name"]
	return ""


func _trade_offer(pid: int, a: Dictionary) -> String:
	var to: int = int(a.get("to", -1))
	if to < 0 or to >= s["players"].size() or to == pid or s["players"][to]["bankrupt"]:
		return "Jugador inválido"
	s["trade_seq"] += 1
	var t: Dictionary = {"id": s["trade_seq"], "from": pid, "to": to, "give": _clean_side(a.get("give")), "get": _clean_side(a.get("get"))}
	var e: String = trade_error(t)
	if e != "":
		return e
	var mine: int = 0
	for x in s["trades"]:
		if x["from"] == pid:
			mine += 1
	if mine >= 3:
		return "Ya tienes 3 ofertas pendientes"
	s["trades"].append(t)
	_log("%s le propone un trato a %s" % [s["players"][pid]["name"], s["players"][to]["name"]])
	_ev("trade", pid)
	return ""


func _find_trade(id: int) -> int:
	for k in s["trades"].size():
		if s["trades"][k]["id"] == id:
			return k
	return -1


func _trade_accept(pid: int, a: Dictionary) -> String:
	var k: int = _find_trade(int(a.get("id", -1)))
	if k < 0 or s["trades"][k]["to"] != pid:
		return "Oferta inválida"
	var t: Dictionary = s["trades"][k]
	var e: String = trade_error(t)
	if e != "":
		return e
	var x: Dictionary = s["players"][t["from"]]
	var y: Dictionary = s["players"][t["to"]]
	x["cash"] += t["get"]["cash"] - t["give"]["cash"]
	y["cash"] += t["give"]["cash"] - t["get"]["cash"]
	for i in t["give"]["props"]:
		s["props"][i]["owner"] = t["to"]
	for i in t["get"]["props"]:
		s["props"][i]["owner"] = t["from"]
	s["trades"].remove_at(k)
	_log("%s acepta el trato de %s" % [y["name"], x["name"]])
	_ev("trade", pid)
	return ""


func _trade_reject(pid: int, a: Dictionary) -> String:
	var k: int = _find_trade(int(a.get("id", -1)))
	if k < 0 or (s["trades"][k]["to"] != pid and s["trades"][k]["from"] != pid):
		return "Oferta inválida"
	var t: Dictionary = s["trades"][k]
	s["trades"].remove_at(k)
	if t["to"] == pid:
		_log("%s rechaza el trato de %s" % [s["players"][pid]["name"], s["players"][t["from"]]["name"]])
	else:
		_log("%s cancela su oferta" % s["players"][pid]["name"])
	return ""


# ---------- modo debug (solo si la interfaz lo permitió) ----------
func _debug(t: String, pid: int, a: Dictionary) -> String:
	if not debug_allowed:
		return "El modo debug está desactivado"
	var p: Dictionary = s["players"][pid]
	match t:
		"debug_money":
			p["cash"] += int(a.get("amount", 10000))
		"debug_infinite":
			if s["infinite"].has(pid):
				s["infinite"].erase(pid)
			else:
				s["infinite"][pid] = true
		"debug_buy_all":
			var n: int = 0
			for i in s["props"]:
				if s["props"][i]["owner"] == -1:
					s["props"][i]["owner"] = pid
					n += 1
			s["pending_buy"] = {}
			_log("[debug] %s se queda con %d propiedades libres" % [p["name"], n])
			_ev("buy", pid)
		"debug_dice":
			s["forced_dice"] = [clampi(int(a.get("d1", 1)), 1, 6), clampi(int(a.get("d2", 1)), 1, 6)]
	return ""


# ---------- historial de dinero y reinicio ----------
# Guarda el dinero de todos. "r" es el número de ciclo completo de jugadores (turno de la gráfica).
func _snapshot(r: int = -1) -> void:
	var c: Array = []
	for p in s["players"]:
		c.append(_net_worth(int(p["id"])))
	s["history"].append({"r": int(s["round"]) if r < 0 else r, "c": c})


func _restart(_pid: int) -> String:
	if s["phase"] != "ended":
		return "La partida no ha terminado"
	for p in s["players"]:
		p["cash"] = int(s["rules"]["start_cash"])
		p["pos"] = 0
		p["in_jail"] = false
		p["jail_turns"] = 0
		p["bankrupt"] = false
	for i in s["props"]:
		s["props"][i] = {"owner": -1, "houses": 0, "mortgaged": false}
	for kind in ["treasure", "surprise"]:
		var l: Array = CARDS[kind].duplicate(true)
		l.shuffle()
		decks[kind] = {"l": l, "i": 0}
	s["log"] = []
	s["moves"] = []
	s["trades"] = []
	s["pending_buy"] = {}
	s["debt"] = {}
	s["auction"] = {}
	s["pot"] = 0
	s["winner"] = -1
	s["infinite"] = {}
	s["forced_dice"] = []
	s["doubles"] = 0
	s["round"] = 0
	s["history"] = []
	s["turn"] = 0
	s["can_roll"] = false
	s["phase"] = "lobby"
	return ""


# ---------- reglas de la partida ----------
func _set_rule(pid: int, a: Dictionary) -> String:
	if s["phase"] != "lobby":
		return "Las reglas solo se cambian antes de empezar"
	if not _is_host(pid):
		return "Solo el anfitrión puede cambiar las reglas"
	var key: String = str(a.get("key", ""))
	if not s["rules"].has(key):
		return "Regla inválida"
	if key == "start_cash":
		var v: int = clampi(int(a.get("value", 1500)), 0, 1000000)
		s["rules"][key] = v
		for p in s["players"]:
			p["cash"] = v
	elif key == "auction_time":
		s["rules"][key] = clampi(int(a.get("value", 60)), 0, 600)
	else:
		s["rules"][key] = bool(a.get("value", false))
	return ""


# Dinero de impuestos y pagos al banco: se acumula para quien caiga en Vacation (si la regla está activa).
func _to_pot(amount: int) -> void:
	if s["rules"]["vacation_cash"]:
		s["pot"] += amount


# ---------- subasta (por turnos: ofertar más o pasar; quien pasa queda fuera) ----------
func _start_auction(idx: int, starter: int) -> void:
	var active: Array = []
	for p in s["players"]:
		if not p["bankrupt"]:
			active.append(int(p["id"]))
	var n: int = s["players"].size()
	var first: int = starter
	for k in range(1, n + 1):
		var cand: int = (starter + k) % n
		if active.has(cand):
			first = cand
			break
	s["auction_seq"] += 1
	s["auction"] = {"idx": idx, "bid": 0, "bidder": -1, "active": active, "turn": first, "aid": s["auction_seq"], "seconds": int(s["rules"]["auction_time"])}
	_log("Subasta de %s: se vende al mejor postor" % squares[idx]["name"])


func _auction_bid(pid: int, a: Dictionary) -> String:
	var au: Dictionary = s["auction"]
	if au.is_empty() or int(au["turn"]) != pid:
		return "No es tu turno en la subasta"
	var amount: int = int(a.get("amount", 0))
	if amount <= int(au["bid"]):
		return "Tu oferta debe superar $%d" % int(au["bid"])
	if amount > int(s["players"][pid]["cash"]):
		return "No tienes tanto dinero"
	au["bid"] = amount
	au["bidder"] = pid
	_log("%s ofrece $%d por %s" % [s["players"][pid]["name"], amount, squares[int(au["idx"])]["name"]], pid)
	_auction_advance(true)
	return ""


func _auction_pass(pid: int) -> String:
	var au: Dictionary = s["auction"]
	if au.is_empty() or int(au["turn"]) != pid:
		return "No es tu turno en la subasta"
	au["active"].erase(pid)
	_log("%s pasa" % s["players"][pid]["name"], pid)
	_auction_advance(true)
	return ""


func _auction_drop(pid: int) -> void:
	var au: Dictionary = s["auction"]
	au["active"].erase(pid)
	if int(au["bidder"]) == pid:
		au["bidder"] = -1
		au["bid"] = 0
	_auction_advance(int(au["turn"]) == pid)


func _auction_advance(move_turn: bool) -> void:
	var au: Dictionary = s["auction"]
	var active: Array = au["active"]
	var bidder: int = int(au["bidder"])
	var others: Array = []
	for x in active:
		if int(x) != bidder:
			others.append(int(x))
	if bidder >= 0 and others.is_empty():
		_auction_finish()
		return
	if bidder < 0 and active.is_empty():
		_log("Nadie ofertó: %s queda sin dueño" % squares[int(au["idx"])]["name"])
		s["auction"] = {}
		return
	if not move_turn:
		return
	var n: int = s["players"].size()
	var from_turn: int = int(au["turn"])
	for k in range(1, n + 1):
		var cand: int = (from_turn + k) % n
		if active.has(cand) and cand != bidder:
			au["turn"] = cand
			return


func _auction_finish() -> void:
	var au: Dictionary = s["auction"]
	var bidder: int = int(au["bidder"])
	var idx: int = int(au["idx"])
	var bid: int = int(au["bid"])
	var p: Dictionary = s["players"][bidder]
	if p["cash"] >= bid:
		p["cash"] -= bid
		s["props"][idx]["owner"] = bidder
		_log("%s gana la subasta de %s por $%d" % [p["name"], squares[idx]["name"], bid], bidder)
		_ev("buy", bidder)
	else:
		_log("%s no pudo pagar: %s queda sin dueño" % [p["name"], squares[idx]["name"]])
	s["auction"] = {}


# ---------- colores de jugador (12 de la paleta, sin repetir) ----------
func _free_color() -> String:
	for c in PALETTE:
		var used: bool = false
		for p in s["players"]:
			if p["color"] == c:
				used = true
		if not used:
			return str(c)
	return str(PALETTE[0])


func remove_last_player() -> bool:
	if s["phase"] != "lobby" or s["players"].is_empty():
		return false
	s["players"].pop_back()
	return true


func _set_color(pid: int, a: Dictionary) -> String:
	if s["phase"] != "lobby":
		return "Los colores se eligen antes de empezar"
	var c: String = str(a.get("color", "")).to_lower()
	if not PALETTE.has(c):
		return "Color inválido"
	for p in s["players"]:
		if int(p["id"]) != pid and p["color"] == c:
			return "Ese color ya está en uso"
	s["players"][pid]["color"] = c
	return ""


# ---------- negociar un trato: el receptor responde con una contraoferta ----------
func _trade_counter(pid: int, a: Dictionary) -> String:
	var k: int = _find_trade(int(a.get("id", -1)))
	if k < 0 or s["trades"][k]["to"] != pid:
		return "Oferta inválida"
	var old: Dictionary = s["trades"][k]
	s["trade_seq"] += 1
	var t: Dictionary = {"id": s["trade_seq"], "from": pid, "to": old["from"], "give": _clean_side(a.get("give")), "get": _clean_side(a.get("get"))}
	var e: String = trade_error(t)
	if e != "":
		return e
	s["trades"].remove_at(k)
	s["trades"].append(t)
	_log("%s negocia: propone un nuevo trato a %s" % [s["players"][pid]["name"], s["players"][int(old["from"])]["name"]], pid)
	_ev("trade", pid)
	return ""


# ---------- fin del tiempo de la subasta (lo dispara el anfitrión) ----------
func _auction_timeout() -> String:
	var au: Dictionary = s["auction"]
	if au.is_empty():
		return "No hay subasta"
	var bidder: int = int(au["bidder"])
	_log("¡Se acabó el tiempo de la subasta!", bidder)
	if bidder >= 0:
		_auction_finish()
	else:
		_log("Nadie ofertó: %s queda sin dueño" % squares[int(au["idx"])]["name"])
		s["auction"] = {}
	return ""


# ---------- anfitrión y patrimonio ----------
# El anfitrión es el primer jugador que entró (la marca "host" viaja con él aunque se reordene).
func _is_host(pid: int) -> bool:
	return pid >= 0 and pid < s["players"].size() and bool(s["players"][pid].get("host", false))


func host_id() -> int:
	for p in s["players"]:
		if bool(p.get("host", false)):
			return int(p["id"])
	return -1


# Patrimonio = dinero + propiedades (hipotecadas valen la mitad) + casas/hoteles al costo de construcción.
func _net_worth(pid: int) -> int:
	var total: int = int(s["players"][pid]["cash"])
	for i in s["props"]:
		var pr: Dictionary = s["props"][i]
		if pr["owner"] != pid:
			continue
		var sq: Dictionary = squares[int(i)]
		if pr["mortgaged"]:
			total += int(float(sq["price"]) / 2.0)
		else:
			total += int(sq["price"])
		total += int(pr["houses"]) * int(sq.get("houseCost", 0))
	return total


# ---------- vender una propiedad al banco por la mitad de su precio (sin casas ni hoteles) ----------
func _sell_property(pid: int, a: Dictionary) -> String:
	var idx: int = _owned(pid, a)
	if idx < 0:
		return "No puedes vender eso"
	var pr: Dictionary = s["props"][idx]
	if int(pr["houses"]) > 0:
		return "Vende primero las casas y hoteles"
	for k in group_squares(idx):
		if int(s["props"][k]["houses"]) > 0:
			return "Vende primero las casas del grupo (perderías el monopolio)"
	if pr["mortgaged"]:
		return "Primero deshipoteca la propiedad"
	var value: int = int(float(squares[idx]["price"]) / 2.0)
	s["players"][pid]["cash"] += value
	pr["owner"] = -1
	_log("%s vende %s al banco por $%d" % [s["players"][pid]["name"], squares[idx]["name"], value], pid)
	_ev("sell_property", pid)
	return ""


# Si el jugador consigue dinero suficiente (vendiendo, hipotecando, tratos...), la deuda se paga sola.
func _auto_settle() -> void:
	var d: Dictionary = s["debt"]
	if d.is_empty():
		return
	var p: Dictionary = s["players"][int(d["pid"])]
	if int(p["cash"]) < int(d["amount"]):
		return
	p["cash"] -= int(d["amount"])
	if int(d["to"]) >= 0:
		s["players"][int(d["to"])]["cash"] += int(d["amount"])
	else:
		_to_pot(int(d["amount"]))
	s["debt"] = {}
	_log("%s paga su deuda de $%d" % [p["name"], int(d["amount"])], int(p["id"]))
