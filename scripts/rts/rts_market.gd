extends RefCounted
class_name RTSMarket
## Market trading with Jade as the currency (data/buildings.json "MK" -> "market").
## Each team has its own prices. Buying a lot of a resource makes the next one dearer,
## selling makes it cheaper, and prices drift back toward base over time.
##   buy   : pay Jade, get `lot` of a resource
##   sell  : give `lot` of a resource, get Jade
##   exchange(from, to): sell `lot` of `from` and buy `lot` of `to` in one step
## Rules are the same for human players and the AI; a finished Market is required.

const RESOURCES := ["food", "wood", "stone", "gold"]

var lot: int = 100
var base_price: Dictionary = {"food": 20, "wood": 20, "stone": 26, "gold": 30}
var spread: float = 0.30
var step: float = 0.05
var min_mult: float = 0.40
var max_mult: float = 3.0
var recover_per_min: float = 0.06
var mult: Dictionary = {}  # resource -> current price multiplier
var owner_rm: ResourceManager  # owner's economy: market research changes the fee and price swing


func _init() -> void:
	var cfg: Dictionary = GameData.building("MK").get("market", {})
	lot = int(cfg.get("lot", lot))
	var bp: Variant = cfg.get("base_price", {})
	if bp is Dictionary:
		for k in (bp as Dictionary).keys():
			base_price[str(k)] = int(bp[k])
	spread = float(cfg.get("spread", spread))
	step = float(cfg.get("step", step))
	min_mult = float(cfg.get("min_mult", min_mult))
	max_mult = float(cfg.get("max_mult", max_mult))
	recover_per_min = float(cfg.get("recover_per_min", recover_per_min))
	for r in RESOURCES:
		mult[r] = 1.0


## Jade paid to buy one lot of `res`.
func buy_price(res: String) -> int:
	return maxi(1, roundi(float(base_price.get(res, 20)) * float(mult.get(res, 1.0)) * (1.0 + _spread() * 0.5)))


## Jade received for selling one lot of `res`.
func sell_price(res: String) -> int:
	return mini(buy_price(res) - 1, maxi(1, roundi(float(base_price.get(res, 20)) * float(mult.get(res, 1.0)) * (1.0 - _spread() * 0.5))))


func _spread() -> float:
	return spread * (owner_rm.effect_mult("market", "spread") if owner_rm != null else 1.0)


func _step() -> float:
	return step * (owner_rm.effect_mult("market", "step") if owner_rm != null else 1.0)


func tick(delta: float) -> void:
	var k := recover_per_min * delta / 60.0
	for r in RESOURCES:
		var m := float(mult[r])
		mult[r] = move_toward(m, 1.0, k * maxf(absf(m - 1.0), 0.05) * 4.0)


## Returns "" on success, otherwise why the trade failed.
func buy(rm: ResourceManager, res: String) -> String:
	if not RESOURCES.has(res):
		return "Cannot buy that"
	var p := buy_price(res)
	if rm.jade < p:
		return "Not enough Jade (%d needed)" % p
	if rm.get_amount(res) + lot > ResourceManager.MAX_RESOURCE:
		return "Storage full"
	rm.add_resource("jade", -p)
	_credit(rm, res, lot)
	mult[res] = minf(max_mult, float(mult[res]) * (1.0 + _step()))
	return ""


func sell(rm: ResourceManager, res: String) -> String:
	if not RESOURCES.has(res):
		return "Cannot sell that"
	if rm.get_amount(res) < lot:
		return "Need %d %s to sell" % [lot, res.capitalize()]
	var p := sell_price(res)
	_credit(rm, res, -lot)
	_credit(rm, "jade", p)
	mult[res] = maxf(min_mult, float(mult[res]) * (1.0 - _step()))
	return ""


## Sell one lot of `from`, then buy one lot of `to`. Checked up front so it never half-runs.
func exchange(rm: ResourceManager, from: String, to: String) -> String:
	if from == to or not RESOURCES.has(from) or not RESOURCES.has(to):
		return "Pick two different resources"
	if rm.get_amount(from) < lot:
		return "Need %d %s to exchange" % [lot, from.capitalize()]
	if rm.jade + sell_price(from) < buy_price(to):
		return "Not enough Jade to cover the difference"
	var err := sell(rm, from)
	if err.is_empty():
		err = buy(rm, to)
	return err


## Credit without counting it as "gathered" (objectives read gathered_total).
func _credit(rm: ResourceManager, res: String, amount: int) -> void:
	match res:
		"food": rm.food = clampi(rm.food + amount, 0, ResourceManager.MAX_RESOURCE)
		"wood": rm.wood = clampi(rm.wood + amount, 0, ResourceManager.MAX_RESOURCE)
		"stone": rm.stone = clampi(rm.stone + amount, 0, ResourceManager.MAX_RESOURCE)
		"gold": rm.gold = clampi(rm.gold + amount, 0, ResourceManager.MAX_RESOURCE)
		"jade": rm.jade = clampi(rm.jade + amount, 0, ResourceManager.MAX_RESOURCE)
	rm.resources_changed.emit()
