--!nonstrict
-- Good Boy by ekiy : un chien de compagnie pour GTA VI (VISE).
--
-- Clavier : K = appeler, Maj + K = renvoyer, J = reste / suis-moi, U = race suivante, Maj + U = race precedente,
-- L = tenue suivante (collier, harnais, pelage...), Maj + L = tenue precedente
-- N = laisse (il lui faut un collier ou un harnais), Maj + N = change la laisse de main
-- B = la balle (elle se ramasse et se lance à la main)
-- Telephone : les memes ordres dans Contacts (pratique a la manette)
--
-- Le chien te suit, monte en voiture avec toi, te rejoint quand tu es loin,
-- et attaque ceux qui se battent contre toi ou que tu frappes en premier (jamais la police, jamais toi).

local VERSION = "1.14.0"
local MOD = "Good Boy by ekiy"
local NAME = "Rex" -- change le nom ici
local DEFEND = true -- false : il n'attaque jamais
local MESSAGES = false -- true : affiche les petits messages en bas de l'ecran

local BREEDS = {
	{ "Berger allemand", "crm_dog_shepherdgerman_m_00" },
	{ "Labrador", "crm_dog_retrieverlabrador_m_00" },
	{ "Rottweiler", "crm_dog_rottweiler_m_00" },
	{ "Malinois", "crm_dog_malinoisbelgian_m_00" },
	{ "Doberman", "crm_dog_pinscherdoberman_m_00" },
	{ "Border collie", "crm_dog_collieborder_m_00" },
	{ "Boxer", "crm_dog_boxer_m_00" },
	{ "Pitbull", "crm_dog_terrierbullpitamerican_m_00" },
	{ "Berger australien", "crm_dog_shepherdaustralian_m_00" },
	{ "Foxhound américain", "crm_dog_foxhoundamerican_m_00" },
	{ "Caniche royal", "crm_dog_poodlestandard_m_00" },
	{ "Catahoula", "crm_dog_catahoulacur_m_00" },
	{ "Chien de Caroline", "crm_dog_carolina_m_00" },
	{ "Bouledogue français", "crm_dog_bulldogfrench_m_00", "small" },
	{ "Teckel", "crm_dog_dachshund_m_00", "small" },
	{ "Chihuahua", "crm_dog_chihuahua_m_00", "small" },
	{ "Yorkshire", "crm_dog_terrieryorkshire_m_00", "small" },
	{ "Bichon maltais", "crm_dog_maltese_m_00", "small" },
}

local NEAR_M = 3.0 -- assez pres : il s'arrete
local FAR_M = 45.0 -- plus loin : il est ramene derriere toi
local THINK_S = 0.5
local GUARD_S = 1.0
local GUARD_M = 25.0
local FIGHT_S = 20.0
local COP = vise.joaat("COP")
local SEAT_UP = 0.0 -- plus haut (+) ou plus bas (-) sur le siege, en metres
local BOARD_M = 1.3
local DOOR_S = 0.6 -- la portiere s'ouvre avant le saut
local ROLLING = 4.0 -- vehicule qui roule (m/s) : pas de saut, il est place direct
local BOARD_S = 4.0 -- pas arrive a la voiture apres ce temps : il est mis dedans
-- Seat bone, the game's seat number, its door, the door in front of it (2-door cars) and
-- that door's seat; the back first, the front is for mission people.
local SEATS = {
	{ "seat_pside_r", 2, 3, 1, "seat_pside_f" },
	{ "seat_dside_r", 1, 2, 0, "seat_dside_f" },
	{ "seat_pside_f", 0, 1 },
}
local SIT = "ambient@scenarios@creatures@land@mammal@dog@%s@sitting@base"
local SIT_CLIPS = { "base" }

-- The last events are kept in scripts/.data/good_boy.json, to see what went wrong.
local clock = 0.0
local diary = {}
local function log(m)
	vise.log("good boy: " .. m)
	table.insert(diary, string.format("%.1f %s", clock, m))
	if #diary > 80 then
		table.remove(diary, 1)
	end
	pcall(vise.storage.set, "journal", diary)
end

-- Every native goes through here: a refusal is written once in the diary, never thrown.
local refused = {}
local function outcome(name, fine, ...)
	if fine then
		return true, ...
	end
	refused[name] = (refused[name] or 0) + 1
	if refused[name] == 1 then
		log(string.format("%s refused: %s", name, tostring((...))))
	end
	return false
end

local function call(name, sig, ...)
	return outcome(name, pcall(vise.native.call, name, sig, ...))
end

-- The native's answer when it is of the kind wanted, else nil.
local function ask(kind, name, sig, ...)
	local fine, a, b, c = call(name, sig, ...)
	if fine and type(a) == kind then
		return a, b, c
	end
	return nil
end

local function valid(h)
	if type(h) ~= "string" then
		return false
	end
	return vise.native.handle_valid(h)
end

local function scrap(o)
	if not valid(o) then
		return
	end
	call("ENTITY::DETACH_ENTITY", "h,b,b->", o, false, false)
	local doomed = buffer.fromstring(o)
	call("OBJECT::DELETE_OBJECT", "buf->", doomed)
end
local function text_buffer(s)
	local b = buffer.create(#s + 1)
	buffer.writestring(b, 0, s)
	return b
end

local function say(body)
	if not MESSAGES then
		return
	end
	call("VISE::_SHOW_HINT", "buf,buf,f32,u32,u32,u32,u32->i32", text_buffer(NAME), text_buffer(body), 4.0, 0, 0, 0, 0)
end

local function me()
	local p = ask("string", "PLAYER::PLAYER_PED_ID", "->h")
	return if valid(p) then p else nil
end

local function position(e)
	return ask("number", "ENTITY::GET_ENTITY_COORDS", "h,b->v3", e, true)
end

local function heading(e)
	return ask("number", "ENTITY::GET_ENTITY_HEADING", "h->f32", e) or 0.0
end

local function alive(e)
	return ask("boolean", "ENTITY::IS_ENTITY_DEAD", "h->b", e) == false
end
local function in_vehicle(p)
	local ok, inside = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", p, false, true, false)
	return ok and inside == true
end

local function dist(x1, y1, x2, y2)
	local dx, dy = x1 - x2, y1 - y2
	return math.sqrt(dx * dx + dy * dy)
end

local function model_of(e)
	return string.upper(ask("string", "ENTITY::GET_ENTITY_MODEL", "h->u64", e) or "")
end

-- One of the game's area searches, as a plain list of the people in it.
local function search(list_no, x, y, z, r)
	local people = {}
	local bag = ask("number", "ITEMSETS::CREATE_ITEMSET", "b->i32", true)
	if bag == nil then
		return people
	end
	call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", x, y, z, r, bag, list_no)
	local left = ask("number", "ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", bag) or 0
	while left > 0 do
		left -= 1
		local slot = ask("number", "ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", left, bag)
		local who = if slot ~= nil then ask("string", "MISC::_GET_PED_FROM_INDEXED_ITEM", "i32->h", slot) else nil
		if valid(who) then
			table.insert(people, who)
		end
	end
	call("ITEMSETS::DESTROY_ITEMSET", "i32->", bag)
	return people
end

-- The search that lists people isn't documented: the first one that ever returns somebody is kept.
local people_list = nil
local function people_near(x, y, z, r)
	if people_list ~= nil then
		return search(people_list, x, y, z, r)
	end
	for _, list_no in { 3, 1 } do
		local people = search(list_no, x, y, z, r)
		if #people > 0 then
			people_list = list_no
			return people
		end
	end
	return {}
end
local breed = 1
do
	local ok, saved = pcall(vise.storage.get, "breed")
	if ok and type(saved) == "number" and BREEDS[saved] ~= nil then
		breed = saved
	end
end

-- The look he wears for each model, by the game's own look hash.
local looks = {}
do
	local ok, saved = pcall(vise.storage.get, "looks")
	if ok and type(saved) == "table" then
		looks = saved
	end
end

local st = {
	leash = false,
	side = "L", -- the hand that holds the leash
	hurt = {}, -- since when each person was seen hurt by the player
	calm_at = 0.0,
	leash_kind = 0,
	outfit = nil, -- the look asked for
	outfit_on = false,
	outfit_at = 0.0,
	phase = "none", -- none, coming, here
	dog = nil,
	model = nil,
	order = nil, -- the dog on his way: spot, since, others (set once he is asked of the game)
	stay = false,
	band = 0,
	task_at = -99.0,
	think_at = 0.0,
	guard_at = 0.0,
	enemy = nil,
	enemy_at = 0.0,
	car = nil, -- the vehicle he sits in
	seat = nil,
	wait_at = nil, -- since when he is walking to it
	target = nil, -- the seat he walks to
	move = nil, -- the jump in or out under way
	door_car = nil, -- a door we opened
	door = nil,
	door_at = 0.0,
	door_again = 0.0,
	swap_at = nil, -- a new breed was picked: the dog is changed then
	lost = 0, -- times the game took him away
	lost_at = nil,
	was_seated = false, -- the player sat in it: from there he can only be getting out
	height = 0.5, -- his origin over his paws
	sit_dict = nil,
	clip = 1,
}

do
	local ok, saved = pcall(vise.storage.get, "side")
	if ok and saved == "R" then
		st.side = "R"
	end
end

local function drop_outfit()
	if st.outfit ~= nil then
		call("MISC::_RELEASE_OUTFIT_REQUEST", "h->", st.outfit)
	end
	st.outfit, st.outfit_on = nil, false
end

-- What the looks are, seen in game on the Rottweiler (2026-12-29); other breeds share codes.
local COLLAR, HARNESS, SPECIAL, OTHER, BARE = 1, 2, 3, 4, 5 -- also the order they come in
local KIND_NAMES = { "Collier", "Harnais", "Tenue spéciale", "Autre tenue", "Sans collier" }
local KINDS = {
	[0x839254FF] = COLLAR,
	[0x30A27943] = COLLAR,
	[0xB2863C7A] = COLLAR,
	[0xB4C1EC4C] = COLLAR,
	[0x19B3C3C0] = COLLAR,
	[0x6C7F51A2] = HARNESS,
	[0xD56D8A3A] = BARE,
}

-- The game's looks for a model, collars first, each { hash, name }: a script array, count at +8, 16 bytes each from +0x28, the
-- look's name hash first.
local function list_looks(model)
	local ok, at = call("MISC::_GET_KIT_ENTRIES_FOR_MODEL", "u64->u64", model)
	if not ok or at == nil then
		return {}
	end
	local head = vise.memory.read(at, 0x28)
	if head == nil then
		return {}
	end
	local n = buffer.readu32(head, 0x08)
	if n == 0 or n > 200 or buffer.readu32(head, 0x10) ~= 0x10 then
		return {}
	end
	local data = vise.memory.read(at, 0x28 + n * 16)
	local groups = { {}, {}, {}, {}, {} }
	if data ~= nil then
		for i = 0, n - 1 do
			local h = buffer.readu32(data, 0x28 + i * 16)
			if h ~= 0 then
				-- the last field is 1 for the looks the game gives out by itself
				local common = buffer.readu8(data, 0x28 + i * 16 + 12) == 1
				table.insert(groups[KINDS[h] or (if common then OTHER else SPECIAL)], h)
			end
		end
	end
	local out = {}
	for kind, group in groups do
		for i, h in group do
			table.insert(out, { hash = h, kind = kind, name = KIND_NAMES[kind] .. (if #group > 1 then " " .. i else "") })
		end
	end
	return out
end

local function ask_look(hash)
	drop_outfit()
	local ok, req = call("VISE::_REQUEST_MODEL_OUTFIT", "u64,u32->h", st.model, hash)
	if not ok or type(req) ~= "string" or req == string.rep("\0", 16) then
		log(string.format("look %08X refused", hash))
		return false
	end
	st.outfit, st.outfit_on, st.outfit_at = req, false, clock
	return true
end

local function look_tick()
	if st.outfit == nil or st.outfit_on then
		return
	end
	local ok, loaded = call("MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", st.outfit)
	if ok and loaded == true then
		local _, put = call("INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", st.dog, st.outfit, false)
		st.outfit_on = true
		log("look on: " .. tostring(put))
	elseif not ok or clock - st.outfit_at > 12 then
		log("look did not load")
		drop_outfit()
	end
end

-- The leash: LEASH_N short thin pieces laid along a simulated cord. The piece is the game's
-- cigarette (8 cm along its y, 8 mm thick). 15 more make the loop tied round the wrist.
-- The game has no leash under any of 23 814 names tried.
local LEASH_MODEL = vise.mm3_64("prop_am_cigarette_01b")
local LEASH_N = 44
local LEASH_ALL = LEASH_N + 15
local LOOP_R = 0.036
local LEASH_PIECE_MID = 0.0065 -- the piece's middle along its y
local LEASH_M = 2.6 -- the cord's full length
local LEASH_PIECE_LEN = 0.081
local LEGS_R = 0.26 -- the cord goes round the player's legs, not through them
local LEASH_SHOW_M, LEASH_HIDE_M = 5.0, 6.5
local leash = { objs = {}, spots = {}, next = 1, asked_at = 0.0, shown = false, bones = {} }

local function leash_hide()
	if leash.shown then
		for _, o in leash.objs do
			if valid(o) then
				call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", o, false)
			end
		end
	end
	leash.shown, leash.pos = false, nil
end

local function leash_drop()
	for _, o in leash.objs do
		scrap(o)
	end
	st.leash = false
	leash = { objs = {}, spots = {}, next = 1, asked_at = 0.0, shown = false, bones = {} }
end

-- The ball: phase nil, make, place, down, held, loose, fly, take, bring. The player throws it himself.
local ball = {}
local ball_told = false -- how to throw it is said once
local function ball_drop()
	scrap(ball.ent)
	if ball.releash then
		st.leash_back = true
	end
	ball = {}
end

local function forget()
	ball.releash = nil
	ball_drop()
	leash_drop()
	drop_outfit()
	st.phase, st.order, st.dog, st.enemy, st.stay, st.band = "none", nil, nil, nil, false, 0
	st.car, st.seat, st.wait_at, st.sit_dict, st.target, st.move = nil, nil, nil, nil, nil, nil
end

local function stand()
	call("TASK::TASK_STAND_STILL", "h,i32->", st.dog, -1)
	st.band = 0
end

local function shut_door()
	if st.door ~= nil and valid(st.door_car) then
		call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", st.door_car, st.door, false)
	end
	st.door_car, st.door = nil, nil
end

local function open_door(v, door)
	if door == nil then
		return
	end
	if st.door == door and st.door_car == v then
		-- asked again now and then: the game may shut it while he is on his way
		if clock >= st.door_again then
			st.door_again = clock + 0.5
			call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, door, false, false)
		end
		return
	end
	shut_door()
	call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", v, door, false, false)
	st.door_car, st.door, st.door_at, st.door_again = v, door, clock, clock + 0.5
end

local function remove_dog()
	shut_door()
	local d = st.dog
	forget()
	if d ~= nil and valid(d) then
		call("ENTITY::DETACH_ENTITY", "h,b,b->", d, false, false)
		call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", d, true, true)
		call("PED::DELETE_PED", "buf->", buffer.fromstring(d))
	end
end

-- Behind the player (forward is (-sin h, cos h)).
local function spot_behind(p, metres)
	local x, y, z = position(p)
	if x == nil then
		return nil
	end
	local h = heading(p)
	return { x + math.sin(h) * metres, y - math.cos(h) * metres, z, h }
end

local function ask_dog(p)
	if in_vehicle(p) then
		say("Descends d'abord du véhicule.")
		return
	end
	local spot = spot_behind(p, 2.5)
	if spot ~= nil then
		st.model = vise.mm3_64(BREEDS[breed][2])
		st.order = { spot = spot, since = clock }
		st.phase = "coming"
		log("asked for " .. BREEDS[breed][2])
	end
end

local function order_failed(note, message)
	forget()
	log(note)
	say(message)
end

-- What makes a dog of the street ours.
local OURS = {
	{ "ENTITY::SET_ENTITY_VISIBLE", "h,b->", true },
	{ "ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", true },
	{ "ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", true, true },
	{ "PED::SET_PED_KEEP_TASK", "h,b->", true },
	{ "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", true },
	{ "PED::_BLOCK_PED_CLEANUP_FOR_TIME", "h,f32->", 3600.0 },
}

-- One of the player's own people for the game: its fights then don't set him on the player.
local function befriend(d, p)
	local group = ask("string", "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", p) or ask("number", "PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", p)
	if group ~= nil then
		call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", d, group)
	end
end

-- The game sometimes sets him on the player in a fight: he is stopped at once.
local function never_me(p)
	if clock < st.calm_at then
		return
	end
	st.calm_at = clock + 0.15
	local d = st.dog
	if st.car ~= nil or st.move ~= nil or not valid(d) then
		return
	end
	if ask("boolean", "PED::IS_PED_IN_COMBAT", "h,h->b", d, p) == true then
		call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", d, false, false)
		befriend(d, p)
		st.band, st.task_at, st.enemy_task = 0, -99.0, nil
		log("he turned on the player: stopped")
	end
end

local function welcome(d)
	for _, rule in OURS do
		call(rule[1], rule[2], d, table.unpack(rule, 3))
	end
	local p = me()
	if p ~= nil then
		befriend(d, p)
	end
	st.order, st.dog, st.phase, st.hurt = nil, d, "here", {}
	st.stay, st.band, st.enemy = false, 0, nil
	log("dog is here")
	local worn = looks[BREEDS[breed][2]]
	if type(worn) == "number" then
		ask_look(worn)
	end
	say(BREEDS[breed][1] .. " : il te suit !")
end

-- The dogs of his breed around the spot, as a set.
local function his_kind(spot)
	local set, wanted = {}, string.upper(st.model)
	for _, e in people_near(spot[1], spot[2], spot[3], 15.0) do
		if model_of(e) == wanted then
			set[e] = true
		end
	end
	return set
end

-- One look a frame at the dog on his way: model, then the game's yes, then the newcomer.
local function order_tick()
	local order = st.order
	local waited = clock - order.since
	local x, y, z, h = table.unpack(order.spot)
	if order.others ~= nil then
		for e in his_kind(order.spot) do
			if order.others[e] == nil then
				welcome(e)
				return
			end
		end
		if waited > 6 then
			order_failed("dog did not appear", "Le chien n'est pas apparu. Réessaie.")
		end
		return
	end
	call("STREAMING::REQUEST_MODEL", "u64->", st.model)
	if ask("boolean", "STREAMING::HAS_MODEL_LOADED", "u64->b", st.model) ~= true then
		if waited > 10 then
			order_failed("model did not load", "Cette race ne se charge pas. Essaie une autre (U).")
		end
		return
	end
	local others = his_kind(order.spot)
	local answer = ask("number", "VISE::_CREATE_PED", "u64,v3,f32->i32", st.model, x, y, z + 0.3, h)
	if answer == 1 then
		order.others, order.since = others, clock
	elseif answer ~= 0 or waited > 15 then -- 0: not now, asked again
		order_failed("the game refused the dog: " .. tostring(answer), "Le jeu refuse pour l'instant. Réessaie ailleurs.")
	end
end
-- Someone fighting the player, or hurt by him a moment ago, police left out.
local function find_enemy(p, x, y, z)
	local best, best_d = nil, GUARD_M
	for _, e in people_near(x, y, z, GUARD_M) do
		if e ~= p and e ~= st.dog and alive(e) then
			local fighting = ask("boolean", "PED::IS_PED_IN_COMBAT", "h,h->b", e, p) == true
			if not fighting and ask("boolean", "ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b->b", e, p, true) == true then
				st.hurt[e] = st.hurt[e] or clock
				fighting = clock - st.hurt[e] < FIGHT_S
			end
			if fighting then
				local _, group = call("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", e)
				if group ~= COP then
					local ex, ey = position(e)
					if ex ~= nil then
						local d = dist(ex, ey, x, y)
						if d < best_d then
							best, best_d = e, d
						end
					end
				end
			end
		end
	end
	return best
end

-- The vehicle the player sits in or is getting into.
local function player_car(p)
	if not in_vehicle(p) then
		st.was_seated = false
		return nil
	end
	local ok, v = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", p, false)
	if not ok or not valid(v) then
		return nil
	end
	local ok_s, seated = call("PED::IS_PED_SITTING_IN_VEHICLE", "h,h->b", p, v)
	if ok_s and seated == true then
		st.was_seated = true
		return v
	end
	-- Not seated yet: getting in counts too, so the dog gets in with him.
	return if st.was_seated then nil else v
end

local function measure_height(d)
	local x, y, z = position(d)
	if x == nil then
		return
	end
	local out_z, out_n = buffer.create(16), buffer.create(32)
	local ok, hit = call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z + 0.5, out_z, out_n)
	if ok and hit == true then
		local h = z - buffer.readf32(out_z, 0)
		if h >= 0.1 and h <= 1.0 then
			st.height = h
		end
	end
end

local function sit_ready()
	if st.sit_dict == nil then
		for _, size in { BREEDS[breed][3] or "medium", "medium", "large", "x-large", "small" } do
			local hash = vise.joaat(string.format(SIT, size))
			local ok, yes = call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", hash)
			if ok and yes == true then
				st.sit_dict = hash
				break
			end
		end
		if st.sit_dict == nil then
			st.sit_dict = false
			log("no sitting pose found")
		end
	end
	if not st.sit_dict then
		return false
	end
	local ok, loaded = call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", st.sit_dict)
	if ok and loaded == true then
		return true
	end
	call("STREAMING::REQUEST_ANIM_DICT", "u32->", st.sit_dict)
	return false
end

-- Sits him down; another clip name is tried when the last one did not play.
local function sit_tick(d)
	if not sit_ready() or st.clip > #SIT_CLIPS then
		return
	end
	local clip = vise.joaat(SIT_CLIPS[st.clip])
	if st.sit_asked then
		local ok, on = call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", d, st.sit_dict, clip, 1)
		if ok and on == true then
			st.sit_seen = true
			return
		end
		if not st.sit_seen then
			if clock - st.sit_asked < 1.5 then
				return
			end
			st.clip += 1
			if st.clip > #SIT_CLIPS then
				log("no sitting clip played")
				return
			end
			clip = vise.joaat(SIT_CLIPS[st.clip])
		end
	end
	local b = buffer.create(0x90)
	for at, whole in { [0x08] = st.sit_dict, [0x0C] = clip, [0x38] = 1, [0x40] = 0x30, [0x48] = 1, [0x28] = 0xFFFFFFFF } do
		buffer.writeu32(b, at, whole)
	end
	for at, part in { [0x14] = 1, [0x18] = 1, [0x20] = 0.25, [0x24] = 0.25, [0x50] = -1 } do
		buffer.writef32(b, at, part)
	end
	call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", d, b)
	st.sit_asked = clock
end

local function seat_free(v, n)
	local ok, free = call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", v, n)
	return ok and free == true
end

-- The vehicle's origin and axes (right, forward, up) in the world.
local function frame_of(v)
	local pts = {}
	for i, a in { { 0.0, 0.0, 0.0 }, { 1.0, 0.0, 0.0 }, { 0.0, 1.0, 0.0 }, { 0.0, 0.0, 1.0 } } do
		local ok, x, y, z = call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", v, a[1], a[2], a[3])
		if not ok or type(x) ~= "number" then
			return nil
		end
		pts[i] = { x, y, z }
	end
	return pts
end

local function to_local(f, x, y, z)
	local o = f[1]
	local out = {}
	for i = 1, 3 do
		local a = f[i + 1]
		out[i] = (x - o[1]) * (a[1] - o[1]) + (y - o[2]) * (a[2] - o[2]) + (z - o[3]) * (a[3] - o[3])
	end
	return out[1], out[2], out[3]
end

-- Half the vehicle's width and the height of its underside.
local function body_of(v)
	local ok_m, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
	if ok_m and type(model) == "string" then
		local mn, mx = buffer.create(32), buffer.create(32)
		if call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, mn, mx) then
			local half = (buffer.readf32(mx, 0) - buffer.readf32(mn, 0)) / 2
			local low = buffer.readf32(mn, 8)
			if half > 0.3 and half < 3.0 and low > -4.0 and low < 1.0 then
				return half, low
			end
		end
	end
	return 1.0, -0.6
end

local function bone_place(v, f, name)
	local ok, bone = call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", v, vise.joaat(name))
	if not ok or type(bone) ~= "number" or bone < 0 then
		return nil
	end
	local ok_b, x, y, z = call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", v, bone)
	if not ok_b or type(x) ~= "number" then
		return nil
	end
	local lx, ly, lz = to_local(f, x, y, z)
	if math.abs(lx) > 4 or math.abs(ly) > 12 or math.abs(lz) > 6 then
		return nil
	end
	return { x = lx, y = ly, z = lz }
end

local function has_door(v, door)
	local ok, yes = call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", v, door)
	return ok and yes == true
end

local function door_angle(v, door)
	if door == nil then
		return -1
	end
	local ok, a = call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", v, door)
	return if ok and type(a) == "number" then a else -1
end

local function describe(v, seat)
	local doors = {}
	for i = 0, 5 do
		table.insert(doors, if has_door(v, i) then "1" else "0")
	end
	local _, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
	return string.format("car %s doors %s seat %s door %s at %.2f %.2f %.2f half %.2f low %.2f", tostring(model),
		table.concat(doors), tostring(seat.n), tostring(seat.door), seat.x, seat.y, seat.z, seat.half, seat.low)
end

-- A free seat, how to get to it in this vehicle, and where to stand outside. Back seats
-- first, then the one on the dog's side.
local function find_seat(v)
	local f = frame_of(v)
	if f == nil then
		return nil
	end
	local dx, dy, dz = position(st.dog)
	local dog_x = if dx ~= nil then to_local(f, dx, dy, dz) else 0
	local best, best_score = nil, -1
	for _, s in SEATS do
		local at = if seat_free(v, s[2]) then bone_place(v, f, s[1]) else nil
		if at ~= nil then
			local side = if at.x >= 0 then 1 else -1
			local score = (if s[2] ~= 0 then 2 else 0) + (if dog_x * side > 0 then 1 else 0)
			if score > best_score then
				best_score = score
				best = { n = s[2], x = at.x, y = at.y, z = at.z, side = side, def = s }
			end
		end
	end
	if best == nil then
		return nil
	end
	local s = best.def
	best.door_y = best.y + 0.1
	if has_door(v, s[3]) then
		best.door = s[3]
	elseif s[4] ~= nil and has_door(v, s[4]) then
		best.door = s[4] -- a 2-door car: in by the front door, then to the back
		local front = bone_place(v, f, s[5])
		if front ~= nil then
			best.door_y = front.y
		end
	end
	local half, low = body_of(v)
	best.half = math.max(half, math.abs(best.x) + 0.2)
	best.out_x = best.side * (best.half + 0.7)
	best.low = low + st.height
	best.top = best.z + st.height + SEAT_UP
	return best
end

-- His place on the vehicle: metres in its frame, pitch (nose up) and yaw in radians.
local function hold(d, v, x, y, z, pitch, yaw)
	call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", d, v, -1,
		x, y, z, pitch, 0.0, yaw, false, false, false, true, 2)
end

local function attach_dog(d, v, seat)
	hold(d, v, seat.x, seat.y, seat.top, 0.0, 0.0)
	call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", d, v, false)
end

local function speed_of(v)
	local ok, s = call("ENTITY::GET_ENTITY_SPEED", "h->f32", v)
	return if ok and type(s) == "number" then s else 0.0
end

local function smooth(t)
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- Longer for a high truck or a wide body than for a low car.
local function jump_time(seat, ground)
	local rise = math.max(0, seat.top - ground)
	return math.clamp(0.45 + 0.3 * rise + 0.12 * math.abs(seat.out_x - seat.x), 0.6, 1.4)
end

-- u: 0 on the ground outside, 1 on the seat. The jump out is the same way backwards.
local function jump_place(m, u)
	local s, g = m.seat, m.ground
	local x = g.x + (s.x - g.x) * smooth(u)
	local y0 = g.y + (s.door_y - g.y) * smooth(u / 0.5)
	local y = y0 + (s.y - y0) * smooth((u - 0.5) / 0.5)
	local rise = s.top - g.z
	local z = g.z + rise * smooth(u / 0.6) + (0.06 + 0.06 * math.max(0, rise)) * math.sin(math.pi * u)
	return x, y, z
end

local function start_jump(kind, d, v, seat, ground)
	st.move = { kind = kind, v = v, seat = seat, ground = ground, dur = jump_time(seat, ground.z), at = nil }
	open_door(v, seat.door)
end

local function ground_at(x, y, z)
	local out_z, out_n = buffer.create(16), buffer.create(32)
	local ok, hit = call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z + 0.6, out_z, out_n)
	return if ok and hit == true then buffer.readf32(out_z, 0) else nil
end

-- Out at once: next to the player, on the side away from the vehicle.
local function get_out(p)
	local d, v = st.dog, st.car
	log("out at once")
	st.car, st.seat, st.wait_at, st.target, st.move = nil, nil, nil, nil, nil
	st.band, st.task_at = 0, -99.0
	shut_door()
	call("ENTITY::DETACH_ENTITY", "h,b,b->", d, false, false)
	call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", d, false, false)
	local at = spot_behind(p, 1.5)
	local x, y, z = position(p)
	if at ~= nil and x ~= nil and valid(v) then
		local vx, vy = position(v)
		if vx ~= nil then
			local gap = dist(x, y, vx, vy)
			if gap > 0.5 and gap < 15 then
				at = { x + (x - vx) / gap * 1.3, y + (y - vy) / gap * 1.3, z, heading(p) }
			end
		end
		call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", d, v, true)
	end
	if at ~= nil then
		call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", d, at[1], at[2], at[3], false, false, false, at[4])
	end
end

local function sit_down(d, v, seat)
	call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", d, false, false)
	st.car, st.seat, st.band, st.wait_at, st.target, st.move = v, seat, 0, nil, nil, nil
	st.sit_asked, st.sit_seen = nil, false
	attach_dog(d, v, seat)
	sit_tick(d)
	shut_door()
end

-- Starts the way out by his door; at once when there is no firm ground there.
local function leave(p)
	local d, v, seat = st.dog, st.car, st.seat
	log(string.format("player out: car exists %s speed %.1f", tostring(valid(v)), if valid(v) then speed_of(v) else -1))
	if not valid(v) or not alive(v) or speed_of(v) > ROLLING then
		get_out(p)
		return
	end
	local ok, x, y, z = call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", v, seat.out_x, seat.door_y, seat.low)
	local floor = if ok and type(x) == "number" then ground_at(x, y, z) else nil
	local f = frame_of(v)
	if floor == nil or f == nil or math.abs(floor + st.height - z) > 1.2 then
		log("no firm ground by the door: floor " .. tostring(floor) .. " z " .. tostring(z))
		get_out(p)
		return
	end
	local gx, gy, gz = to_local(f, x, y, floor + st.height)
	start_jump("out", d, v, seat, { x = gx, y = gy, z = gz })
end

-- Every frame of a jump in or out.
local function move_tick(p)
	local m, d = st.move, st.dog
	local v = m.v
	if valid(v) and speed_of(v) <= ROLLING then
		open_door(v, m.seat.door)
	end
	if not valid(v) then
		st.car = v
		get_out(p)
		return
	end
	if m.at == nil then
		if m.seat.door ~= nil and clock - st.door_at < DOOR_S then
			return
		end
		m.at = clock
		log(string.format("jump %s: door %s angle %.2f time %.2f", m.kind, tostring(m.seat.door), door_angle(v, m.seat.door), m.dur))
		if m.kind == "in" then
			st.car, st.seat = v, m.seat
			call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", d, v, false)
		else
			call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", d, false, false)
		end
		-- a walking task keeps his legs going in the air
		call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", d, p, -1, 0.5, 3.0)
	end
	local t = math.clamp((clock - m.at) / m.dur, 0, 1)
	local side = m.seat.side
	if m.kind == "in" then
		local x, y, z = jump_place(m, t)
		-- nose to the vehicle, then turned to its front on the seat
		local yaw = side * math.pi / 2 * (1 - smooth((t - 0.55) / 0.45))
		local pitch = 0.45 * (1 - smooth(t / 0.6)) - 0.2 * math.sin(math.pi * smooth((t - 0.5) / 0.5))
		hold(d, v, x, y, z, pitch, yaw)
		if t >= 1 then
			sit_down(d, v, m.seat)
			log("in the vehicle, seat " .. m.seat.n)
		end
		return
	end
	local x, y, z = jump_place(m, 1 - t)
	local yaw = -side * math.pi / 2 * smooth(t / 0.4)
	local pitch = -0.4 * math.sin(math.pi * smooth((t - 0.25) / 0.75))
	hold(d, v, x, y, z, pitch, yaw)
	if t >= 1 then
		local wx, wy, wz = position(d)
		call("ENTITY::DETACH_ENTITY", "h,b,b->", d, false, false)
		call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", d, false, false)
		if wx ~= nil then
			local floor = ground_at(wx, wy, wz)
			if floor ~= nil and math.abs(floor + st.height - wz) < 1.0 then
				wz = floor + st.height
			end
			call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", d, wx, wy, wz, false, false, false, heading(d))
		end
		call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", d, v, true)
		st.car, st.seat, st.wait_at, st.target, st.move = nil, nil, nil, nil, nil
		st.band, st.task_at = 0, -99.0
		shut_door()
		log(string.format("on the ground: %.1f %.1f %.1f", wx or 0, wy or 0, wz or 0))
	end
end

-- True while the vehicle decides what he does.
local function car_tick(p, d)
	local v = player_car(p)
	if st.car ~= nil then
		if v == st.car then
			if not seat_free(v, st.seat.n) then -- someone took his seat
				local other = find_seat(v)
				if other == nil then
					get_out(p)
					st.no_room = v
					return true
				end
				st.seat = other
				attach_dog(d, v, other)
			end
			local ok, on = call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", d, v)
			if ok and on ~= true then
				attach_dog(d, v, st.seat)
			end
			sit_tick(d)
			return true
		end
		if v == nil and valid(st.car) and in_vehicle(p) then
			return true -- the player is on the way out
		end
		leave(p)
		return true
	end
	if v == nil then
		if st.wait_at ~= nil then
			st.band, st.task_at = 0, -99.0
			shut_door()
		end
		st.wait_at, st.target, st.no_room = nil, nil, nil
		return in_vehicle(p)
	end
	if st.stay or st.no_room == v then
		shut_door()
		st.wait_at, st.target = nil, nil
		if st.band ~= 0 then
			stand()
		end
		return true
	end
	if st.wait_at == nil then
		st.enemy = nil
		measure_height(d)
		sit_ready()
		local seat = find_seat(v)
		if seat == nil then
			st.no_room = v
			log("no seat found")
			say("Pas de place pour lui ici. Il te rejoindra.")
			return true
		end
		st.wait_at, st.target, st.band = clock, seat, 3
		log("getting in: " .. describe(v, seat))
		call("TASK::TASK_GO_STRAIGHT_TO_COORD_RELATIVE_TO_ENTITY", "h,h,v3,f32,i32,i32->", d, v,
			seat.out_x, seat.door_y, 0.0, 3.0, 8000, 0)
		if speed_of(v) <= ROLLING then
			open_door(v, seat.door)
		end
		return true
	end

	st.think_at = clock + 0.1
	local seat = st.target
	if not seat_free(v, seat.n) then
		st.wait_at, st.target = nil, nil -- taken meanwhile: he looks for another
		shut_door()
		return true
	end
	local f = frame_of(v)
	local x, y, z = position(d)
	if f == nil or x == nil then
		return true
	end
	local lx, ly, lz = to_local(f, x, y, z)
	local gap = dist(lx, ly, seat.out_x, seat.door_y)
	local late = clock - st.wait_at >= BOARD_S
	if speed_of(v) > ROLLING then
		shut_door()
		if late then
			log("rolling: put in at once")
			sit_down(d, v, seat)
		end
		return true
	end
	open_door(v, seat.door)
	if gap <= BOARD_M or late then
		log(string.format("at the door: gap %.1f late %s angle %.2f", gap, tostring(late), door_angle(v, seat.door)))
		local from = { x = lx, y = ly, z = lz }
		if gap > 2.5 or lx * seat.side < seat.half * 0.8 then
			from = { x = seat.out_x, y = seat.door_y, z = seat.low }
		end
		start_jump("in", d, v, seat, from)
	end
	return true
end
-- On the leash he keeps up with a run: his steps quicken with the gap.
local function hurry(d, rate)
	if rate == 1 and st.rate == nil then
		return
	end
	call("PED::SET_PED_MOVE_RATE_OVERRIDE", "h,f32->", d, rate)
	st.rate = if rate == 1 then nil else rate
end

local function dog_tick(p)
	local d = st.dog
	if not valid(d) or not alive(d) then
		log(string.format("dog lost: exists %s, in car %s, jump %s", tostring(valid(d)), tostring(st.car ~= nil),
			if st.move ~= nil then st.move.kind else "no"))
		shut_door()
		remove_dog()
		st.lost += 1
		st.lost_at = if st.lost <= 3 then clock + 1 else nil -- he is brought back
		return
	end
	if st.move ~= nil then
		move_tick(p)
		return
	end
	if clock < st.think_at then
		return
	end
	st.think_at = clock + THINK_S

	local x, y, z = position(p)
	local dx, dy, dz = position(d)
	if x == nil or dx == nil then
		return
	end

	if car_tick(p, d) then
		return
	end

	-- A fight under way.
	if st.enemy ~= nil then
		if valid(st.enemy) and alive(st.enemy) and clock - st.enemy_at < FIGHT_S and dist(x, y, dx, dy) < FAR_M then
			-- the game may make him forget whom he is after
			if st.enemy_task == nil or (clock - st.enemy_task > 1.5 and ask("boolean", "PED::IS_PED_IN_COMBAT", "h,h->b", d, st.enemy) == false) then
				st.enemy_task = clock
				call("TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", d, st.enemy, 0, 0, 0, 0)
			end
			return
		end
		st.enemy = nil
		call("TASK::CLEAR_PED_TASKS", "h,b->", d, false)
		st.band, st.task_at = 0, -99.0
	end

	if st.stay and st.leash and dist(x, y, dx, dy) > LEASH_M then
		st.stay = false -- pulled along
	end
	if st.stay then
		if st.band ~= 0 then
			stand()
		end
		return
	end

	if DEFEND and clock >= st.guard_at then
		st.guard_at = clock + GUARD_S
		local enemy = find_enemy(p, x, y, z)
		if enemy ~= nil then
			st.enemy, st.enemy_at, st.enemy_task = enemy, clock, clock
			call("TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", d, enemy, 0, 0, 0, 0)
			log("defending")
			return
		end
	end

	local gap = dist(x, y, dx, dy)
	if gap > FAR_M or math.abs(z - dz) > 12 then
		local at = spot_behind(p, 4.0)
		if at ~= nil then
			call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", d, at[1], at[2], at[3], false, false, false, at[4])
			st.band, st.task_at = 0, -99.0
		end
		return
	end

	if st.leash then
		-- At the player's own pace, never far enough to pull for long.
		st.think_at = clock + 0.2
		local pace = speed_of(p)
		local moving = pace > 1.9
		hurry(d, if moving and gap > 1.5 then math.clamp(1 + (gap - 1.5) * 0.4, 1, 1.6) else 1)
		if leash.shown and moving and gap > (st.far or 0) + 0.5 then
			st.far = gap
			log(string.format("leash gap %.1f at %.1f m/s, dog %.1f m/s", gap, pace, speed_of(d)))
		end
		if gap <= (if moving then 0.8 elseif st.band == 0 then 1.7 else 1.2) then
			if st.band ~= 0 then
				stand()
			end
			return
		end
		local band = if pace > 3 or gap > 2.3 then 3 elseif pace > 1.9 or gap > 1.8 then 2 else 1
		if band ~= st.band or clock - st.task_at > (if moving then 1 else 2) then
			st.band, st.task_at = band, clock
			call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", d, p, -1, if moving then 0.5 else 1.0, band)
		end
		return
	end

	hurry(d, 1)
	if gap <= NEAR_M then
		if st.band ~= 0 then
			stand()
		end
		return
	end
	local band = if gap > 10 then 3 elseif gap > 5 then 2 else 1
	if band ~= st.band or clock - st.task_at > 3 then
		st.band, st.task_at = band, clock
		call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", d, p, -1, 2.0, band)
	end
end

local function do_call(p)
	if st.phase == "here" then
		remove_dog()
		say("Il rentre à la maison.")
	elseif st.phase == "none" then
		st.lost, st.lost_at = 0, nil
		ask_dog(p)
	end
end

-- The key only calls: pressed again, he comes back to the player instead of leaving.
local function do_come(p)
	if st.phase == "here" then
		if st.car == nil and st.move == nil then
			st.stay, st.band, st.task_at = false, 0, -99.0
			say("Il arrive !")
		end
	else
		do_call(p)
	end
end

local function do_stay()
	if st.phase ~= "here" then
		say("Appelle-le d'abord.")
		return
	end
	if st.car ~= nil then
		say("Il est en voiture avec toi.")
		return
	end
	st.stay = not st.stay
	st.band, st.task_at = 0, -99.0
	if st.stay then
		if st.enemy ~= nil then
			st.enemy = nil
			call("TASK::CLEAR_PED_TASKS", "h,b->", st.dog, false)
		end
		stand()
		say("Il reste ici.")
	else
		say("Il te suit.")
	end
end

local function do_breed(p, step)
	if st.phase == "coming" then
		return
	end
	if st.car ~= nil then
		say("Descends d'abord du véhicule.")
		return
	end
	breed = (breed - 1 + (step or 1)) % #BREEDS + 1
	pcall(vise.storage.set, "breed", breed)
	say(string.format("%s (%d/%d)", BREEDS[breed][1], breed, #BREEDS))
	-- Changed once the player stops on a breed, not at every press.
	st.swap_at = if st.phase == "here" then clock + 1.2 else nil
end

-- What he wears now (COLLAR, HARNESS...), nil when it was never picked.
local function worn_kind()
	local worn = looks[BREEDS[breed][2]]
	for _, look in list_looks(st.model) do
		if look.hash == worn then
			return look.kind
		end
	end
	return nil
end

local function can_leash(kind)
	return kind == COLLAR or kind == HARNESS or kind == SPECIAL
end

local function do_leash()
	if st.phase ~= "here" then
		say("Appelle-le d'abord.")
		return
	end
	if st.leash then
		if not leash.shown and clock - leash.asked_at < 3 then
			return -- on its way: a second press doesn't undo it
		end
		leash_drop()
		st.band, st.task_at = 0, -99.0
		say("Laisse enlevée.")
		return
	end
	local kind = worn_kind()
	if not can_leash(kind) then
		say("Mets-lui d'abord un harnais ou un collier (L).")
		return
	end
	st.leash, st.leash_kind, st.stay = true, kind, false
	st.band, st.task_at = 0, -99.0
	leash.asked_at = clock
	say("Laisse attachée. N pour l'enlever, Maj + N pour changer de main.")
	log("leash on, kind " .. kind)
end

local function do_side()
	st.side = if st.side == "R" then "L" else "R"
	pcall(vise.storage.set, "side", st.side)
	leash_hide()
	-- the loop lets go of the other arm first
	for i = LEASH_N + 1, #leash.objs do
		if valid(leash.objs[i]) then
			call("ENTITY::DETACH_ENTITY", "h,b,b->", leash.objs[i], false, false)
		end
	end
	leash.loop, leash.loop_at, leash.no_loop = nil, nil, nil
	leash.bones.hand, leash.bones.arm, leash.bones.finger = nil, nil, nil
	say(if st.side == "R" then "Laisse dans la main droite." else "Laisse dans la main gauche.")
	log("leash side " .. st.side)
end

local function first_bone(e, key, names)
	local b = leash.bones[key]
	if b == nil then
		b = -1
		for _, name in names do
			local ok, i = call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", e, vise.joaat(name))
			if ok and type(i) == "number" and i >= 0 then
				b = i
				log("leash " .. key .. " on " .. name)
				break
			end
		end
		leash.bones[key] = b
	end
	return b
end

local function bone_pos(e, b)
	if b < 0 then
		return nil
	end
	local ok, x, y, z = call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", e, b)
	return if ok and type(x) == "number" then { x, y, z } else nil
end

-- The object just made at a spot, kept out of sight and out of the way.
local function find_object(model, spot)
	local function look(mission)
		local o = ask("string", "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", spot[1], spot[2], spot[3], 0.3, model, 0, mission)
		return if valid(o) and not table.find(leash.objs, o) then o else nil
	end
	local o = look(true) or look(false)
	if o ~= nil then
		call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", o, false)
		call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", o, false, false, false)
	end
	return o
end

local function lay_piece(o, p, bone, m, d)
	call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", o, p, bone,
		m[1] - d[1] * LEASH_PIECE_MID, m[2] - d[2] * LEASH_PIECE_MID, m[3] - d[3] * LEASH_PIECE_MID,
		math.asin(math.clamp(d[3], -1, 1)), 0.0, math.atan2(-d[1], d[2]), false, false, false, false, 2)
end

local function mix(a, ka, b, kb, c, kc)
	local out = {}
	for k = 1, 3 do
		out[k] = a[k] * ka + b[k] * kb + c[k] * kc
	end
	return out
end

local function unit(a)
	local len = math.sqrt(a[1] ^ 2 + a[2] ^ 2 + a[3] ^ 2)
	return if len > 1e-4 then { a[1] / len, a[2] / len, a[3] / len } else nil
end

-- The loop round the wrist. An unseen piece laid on the forearm bone gives that bone's
-- own axes; two turns of six pieces and a knot are then laid once and follow the arm.
-- True when it is tied, or when it couldn't be (the cord then starts in the hand).
local function loop_make(p, f)
	if leash.loop_ped ~= p then
		leash.loop_ped, leash.loop, leash.loop_at, leash.no_loop = p, nil, nil, nil
	end
	if leash.loop ~= nil or leash.no_loop then
		return true
	end
	local arm = first_bone(p, "arm", { "SKEL_" .. st.side .. "_Forearm", "SKEL_" .. st.side .. "_ForeArm" })
	local wrist = bone_pos(p, first_bone(p, "hand", { "SKEL_" .. st.side .. "_Hand" }))
	local elbow = bone_pos(p, arm)
	local anchor = leash.objs[LEASH_N + 1]
	if wrist == nil or elbow == nil then
		leash.no_loop = true
		log("leash: no forearm bone, no loop")
		return true
	end
	if leash.loop_at == nil then
		leash.loop_at = clock
		call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", anchor, p, arm,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2)
		return false
	end
	if clock - leash.loop_at < 0.2 then
		return false
	end
	local fa = frame_of(anchor)
	if fa == nil then
		return false
	end
	local off = math.sqrt((fa[1][1] - elbow[1]) ^ 2 + (fa[1][2] - elbow[2]) ^ 2 + (fa[1][3] - elbow[3]) ^ 2)
	-- the arm must be still enough for the two readings to agree
	if off > 0.015 then
		if clock - leash.loop_at > 6 then
			leash.no_loop = true
			log(string.format("leash: loop not tied, anchor %.3f off", off))
			return true
		end
		return false
	end
	local hx, hy, hz = to_local(fa, wrist[1], wrist[2], wrist[3])
	local h = { hx, hy, hz }
	local u = unit(h)
	-- outwards: the player's left or right
	local s = if st.side == "R" then 1 else -1
	local ox, oy, oz = to_local(fa, fa[1][1] + s * (f[2][1] - f[1][1]), fa[1][2] + s * (f[2][2] - f[1][2]), fa[1][3] + s * (f[2][3] - f[1][3]))
	local v = nil
	if u ~= nil then
		local along = ox * u[1] + oy * u[2] + oz * u[3]
		v = unit({ ox - u[1] * along, oy - u[2] * along, oz - u[3] * along })
	end
	if u == nil or v == nil then
		return false
	end
	local w = { u[2] * v[3] - u[3] * v[2], u[3] * v[1] - u[1] * v[3], u[1] * v[2] - u[2] * v[1] }
	local at = LEASH_N + 2
	for turn = 0, 1 do
		local c = mix(h, 1, u, -0.035 - turn * 0.009, v, 0)
		for i = 0, 5 do
			local a = math.rad(i * 60 + turn * 30)
			local m = mix(c, 1, v, LOOP_R * math.cos(a), w, LOOP_R * math.sin(a))
			lay_piece(leash.objs[at], p, arm, m, mix(v, -math.sin(a), w, math.cos(a), u, 0))
			at += 1
		end
	end
	local knot = mix(h, 1, u, -0.04, v, LOOP_R + 0.006)
	for _, s in { 0.6, -0.6 } do
		lay_piece(leash.objs[at], p, arm, knot, unit(mix(w, 0.8, u, s, v, 0)))
		at += 1
	end
	leash.loop = mix(knot, 1, v, 0.004, u, 0)
	log("leash: loop tied round the wrist")
	return true
end

-- Where the cord leaves the knot.
local function knot_pos()
	local fa = if leash.loop ~= nil then frame_of(leash.objs[LEASH_N + 1]) else nil
	if fa == nil then
		return nil
	end
	local out = {}
	for k = 1, 3 do
		out[k] = fa[1][k]
		for i = 1, 3 do
			out[k] += (fa[i + 1][k] - fa[1][k]) * leash.loop[i]
		end
	end
	return out
end
-- Makes the pieces, a few a frame, high over the dog, each found again at its own spot.
local function leash_make(d)
	if #leash.objs >= LEASH_ALL then
		return true
	end
	if clock - leash.asked_at > 20 then
		log("leash: only " .. #leash.objs .. " pieces made")
		leash_drop()
		say("La laisse n'a pas pu être créée.")
		return false
	end
	call("STREAMING::REQUEST_MODEL", "u64->", LEASH_MODEL)
	local ok, loaded = call("STREAMING::HAS_MODEL_LOADED", "u64->b", LEASH_MODEL)
	if not (ok and loaded == true) then
		return false
	end
	for i, spot in leash.spots do
		local o = find_object(LEASH_MODEL, spot)
		if o ~= nil then
			table.insert(leash.objs, o)
			leash.spots[i] = nil
			if #leash.objs == LEASH_ALL then
				log("leash: all pieces made")
			end
		elseif clock - spot[4] > 3 then
			leash.spots[i] = nil -- asked for again
		end
	end
	local waiting = 0
	for _ in leash.spots do
		waiting += 1
	end
	local x, y, z = position(d)
	for _ = 1, math.min(4, LEASH_ALL - #leash.objs - waiting) do
		if x ~= nil then
			local i = leash.next
			leash.next += 1
			local spot = { x, y + 1 + (i % 64) * 0.4, z + 22, clock }
			local ok_c, r = call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", LEASH_MODEL, spot[1], spot[2], spot[3], false)
			if ok_c and r ~= 0 then
				leash.spots[i] = spot
			end
		end
	end
	return #leash.objs >= LEASH_ALL
end

-- One step of the cord. a: the hand's end, b: the dog's; za, zb: the ground under each.
-- Weight, air, a fixed length, some stiffness (a woven strap bends in curves, not in
-- corners), and the ground, on which it drags.
local function cord_step(a, b, za, zb, dt, body, fd, h)
	local n = LEASH_N
	local pos, old = leash.pos, leash.old
	local span = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
	-- The slack is gathered in the hand: it hangs in a soft curve instead of lying in a heap.
	local want = math.max(math.clamp(span * 1.1 + 0.08, 0.9, LEASH_M), span * 1.002)
	if pos == nil then
		pos, old = {}, {}
		for i = 0, n do
			local u = i / n
			local sag = 0.6 * u * (1 - u)
			pos[i] = { a[1] + (b[1] - a[1]) * u, a[2] + (b[2] - a[2]) * u, a[3] + (b[3] - a[3]) * u - sag }
			old[i] = { pos[i][1], pos[i][2], pos[i][3] }
		end
		leash.pos, leash.old, leash.len, leash.dt = pos, old, want, dt
	end
	leash.len += (want - leash.len) * math.min(1, dt * (if want > leash.len then 12 else 2.5))
	local rest = math.max(leash.len, span * 1.002) / n
	local keep = math.exp(-1.4 * dt) * math.clamp(dt / leash.dt, 0.5, 2)
	leash.dt = dt
	for i = 1, n - 1 do
		local p, o = pos[i], old[i]
		local floor = za + (zb - za) * i / n + 0.01
		local grip = if p[3] <= floor + 0.01 then math.exp(-14 * dt) else 1
		for k = 1, 3 do
			local v = math.clamp((p[k] - o[k]) * keep * (if k < 3 then grip else 1), -0.25, 0.25)
			o[k] = p[k]
			p[k] += v
		end
		p[3] -= 9.8 * dt * dt
	end
	for k = 1, 3 do
		pos[0][k], pos[n][k] = a[k], b[k]
	end
	for i = 1, n - 1 do
		local p, q, r = pos[i - 1], pos[i], pos[i + 1]
		for k = 1, 3 do
			q[k] += ((p[k] + r[k]) / 2 - q[k]) * 0.12
		end
	end
	-- Both ways along the cord in turn, so a pull at one end is felt at the other at once.
	for pass = 1, 16 do
		for j = 0, n - 1 do
			local i = if pass % 2 == 1 then j else n - 1 - j
			local p, q = pos[i], pos[i + 1]
			local dx, dy, dz = q[1] - p[1], q[2] - p[2], q[3] - p[3]
			local len = math.sqrt(dx * dx + dy * dy + dz * dz)
			if len > 1e-6 then
				local wp, wq = if i == 0 then 0 else 1, if i == n - 1 then 0 else 1
				local s = (len - rest) / len / (wp + wq)
				p[1] += dx * s * wp
				p[2] += dy * s * wp
				p[3] += dz * s * wp
				q[1] -= dx * s * wq
				q[2] -= dy * s * wq
				q[3] -= dz * s * wq
			end
		end
	end
	for i = 1, n - 1 do
		local floor = za + (zb - za) * i / n + 0.01
		local q = pos[i]
		if q[3] < floor then
			q[3] = floor
		end
		if q[3] < body[3] + 0.05 then
			local ox, oy = q[1] - body[1], q[2] - body[2]
			local r = math.sqrt(ox * ox + oy * oy)
			if r < LEGS_R and r > 1e-3 then
				q[1], q[2] = body[1] + ox / r * LEGS_R, body[2] + oy / r * LEGS_R
			end
		end
		-- the dog's trunk, a rounded bar along his back: the cord lies on it. Its last two
		-- points are left alone, they lead to the ring.
		if i < n - 2 then
			local lx, ly, lz = to_local(fd, q[1], q[2], q[3])
			local oy, oz = ly - math.clamp(ly, -0.65 * h, 0.6 * h), lz - 0.05 * h
			local r = math.sqrt(lx * lx + oy * oy + oz * oz)
			local push = 0.37 * h - r
			if push > 0 and r > 1e-3 then
				lx, oy, oz = lx / r * push, oy / r * push, oz / r * push
				for k = 1, 3 do
					q[k] += (fd[2][k] - fd[1][k]) * lx + (fd[3][k] - fd[1][k]) * oy + (fd[4][k] - fd[1][k]) * oz
				end
			end
		end
	end
end
local function leash_tick(p, dt)
	if not st.leash then
		return
	end
	local d = st.dog
	if not leash_make(d) then
		return
	end
	local x, y, z = position(p)
	local dx, dy, dz = position(d)
	if x == nil or dx == nil or st.car ~= nil or st.move ~= nil or st.wait_at ~= nil or st.enemy ~= nil or in_vehicle(p) then
		leash_hide()
		return
	end
	local gap = dist(x, y, dx, dy)
	if gap > (if leash.shown then LEASH_HIDE_M else LEASH_SHOW_M) then
		leash_hide()
		return
	end

	local hand = bone_pos(p, first_bone(p, "hand", { "SKEL_" .. st.side .. "_Hand" }))
	local finger = bone_pos(p, first_bone(p, "finger", { "SKEL_" .. st.side .. "_Finger21" }))
	local f, fd = frame_of(p), frame_of(d)
	if f == nil or fd == nil then
		return
	end
	if hand == nil then
		hand = { x, y, z }
	elseif finger ~= nil then
		for k = 1, 3 do
			hand[k] += (finger[k] - hand[k]) * 0.55
		end
	end
	if not loop_make(p, f) then
		leash_hide()
		return
	end
	hand = knot_pos() or hand
	-- The harness's ring is on his back, the collar's behind his neck.
	local h = st.height
	local on_back = st.leash_kind == HARNESS
	local tie, up
	if on_back then
		tie, up = bone_pos(d, first_bone(d, "back", { "SKEL_Spine3", "SKEL_Spine2", "SKEL_Spine1", "SKEL_Spine_Root" })), h * 0.18
	else
		tie, up = bone_pos(d, first_bone(d, "neck", { "SKEL_Neck1", "SKEL_Neck_1", "SKEL_Neck2", "SKEL_Neck_2", "SKEL_Head" })), h * 0.16
	end
	if tie ~= nil then
		-- along the dog's own up, and for the harness a little forward, to its middle
		local back = if on_back then h * -0.08 else 0
		for k = 1, 3 do
			tie[k] += (fd[4][k] - fd[1][k]) * up - (fd[3][k] - fd[1][k]) * back
		end
	else
		local fwd = if on_back then h * 0.3 else h * 0.7
		tie = {}
		for k = 1, 3 do
			tie[k] = fd[1][k] + (fd[3][k] - fd[1][k]) * fwd + (fd[4][k] - fd[1][k]) * h * 0.35
		end
	end

	-- Two people-sized jumps in one frame (a teleport): the cord starts afresh.
	if leash.pos ~= nil and (leash.pos[0][1] - hand[1]) ^ 2 + (leash.pos[0][2] - hand[2]) ^ 2 > 4 then
		leash.pos = nil
	end
	local step = math.clamp(dt, 0.001, 0.05) / 3
	for _ = 1, 3 do
		cord_step(hand, tie, z - 1.0, dz - h, step, { x, y, z }, fd, h)
	end

	for i = 1, LEASH_N do
		local q0, q = leash.pos[i - 1], leash.pos[i]
		local ax, ay, az = to_local(f, q0[1], q0[2], q0[3])
		local bx, by, bz = to_local(f, q[1], q[2], q[3])
		local lx, ly, lz = bx - ax, by - ay, bz - az
		local len = math.sqrt(lx * lx + ly * ly + lz * lz)
		local o = leash.objs[i]
		if not valid(o) then
			log("leash: a piece was taken away")
			leash_drop()
			return
		end
		if len > 1e-4 then
			-- pieces overlap; the last one ends at the ring instead of sticking out past it
			local mid = LEASH_PIECE_MID + (if i == LEASH_N then math.max(0, LEASH_PIECE_LEN - len) / 2 else 0)
			call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", o, p, -1,
				(ax + bx) / 2 - lx / len * mid, (ay + by) / 2 - ly / len * mid, (az + bz) / 2 - lz / len * mid,
				math.asin(math.clamp(lz / len, -1, 1)), 0.0, math.atan2(-lx, ly), false, false, false, false, 2)
		end
	end
	if not leash.shown then
		leash.shown = true
		for i, o in leash.objs do
			if i <= LEASH_N or (leash.loop ~= nil and i > LEASH_N + 1) then
				call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", o, true)
			end
		end
		log("leash shown")
	end
end

local function do_look(_p, step)
	if st.phase ~= "here" then
		say("Appelle-le d'abord.")
		return
	end
	if st.swap_at ~= nil then
		return
	end
	local list = list_looks(st.model)
	if #list == 0 then
		say("Pas d'autre tenue pour cette race.")
		return
	end
	local name = BREEDS[breed][2]
	local i = if (step or 1) > 0 then 0 else 1
	for n, look in list do
		if look.hash == looks[name] then
			i = n
		end
	end
	i = (i - 1 + (step or 1)) % #list + 1
	local look = list[i]
	looks[name] = look.hash
	pcall(vise.storage.set, "looks", looks)
	log(string.format("look %d/%d %08X %s", i, #list, look.hash, look.name .. " " .. name))
	if ask_look(look.hash) then
		say(string.format("%s (%d/%d)", look.name, i, #list))
		if st.leash then
			if can_leash(look.kind) then
				st.leash_kind = look.kind
			else
				leash_drop()
			end
		end
	else
		say(string.format("%s (%d/%d) : refusée par le jeu, essaie la suivante.", look.name, i, #list))
	end
end

local BALL_MODEL = vise.mm3_64("prop_am_tennis_ball_01a")
local BALL_R = 0.038

local function ball_step(phase)
	ball.phase, ball.at, ball.task_at = phase, clock, -99.0
end

local function ball_put(x, y, z)
	call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", ball.ent, x, y, z, false, false, false, 0.0)
end

local function do_ball(p)
	if st.phase ~= "here" then
		say("Appelle-le d'abord.")
	elseif in_vehicle(p) or st.car ~= nil or st.move ~= nil then
		say("Pas en voiture.")
	elseif st.enemy ~= nil then
		say(NAME .. " se bat, attends un peu.")
	elseif ball.phase == "held" then
		say("Tu as la balle en main : lance-la, il ira la chercher.")
	elseif ball.phase == "down" then
		-- by his feet again if it was left behind
		ball_step("place")
	elseif ball.phase ~= nil then
		say(NAME .. " s'occupe déjà de la balle.")
	else
		ball_step("make")
	end
end

local function ball_make(p)
	if clock - ball.at > 6 then
		log("ball: not made")
		say("La balle n'a pas pu être créée.")
		ball_drop()
		return
	end
	call("STREAMING::REQUEST_MODEL", "u64->", BALL_MODEL)
	local ok, loaded = call("STREAMING::HAS_MODEL_LOADED", "u64->b", BALL_MODEL)
	if not (ok and loaded == true) then
		return
	end
	if ball.spot ~= nil and clock - ball.spot[4] < 1.5 then
		local o = find_object(BALL_MODEL, ball.spot)
		if o ~= nil then
			ball.ent = o
			ball_step("place")
		end
		return
	end
	local x, y, z = position(p)
	if x ~= nil then
		local spot = { x + 1.5, y + 1.5, z + 20, clock }
		local ok_c, r = call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", BALL_MODEL, spot[1], spot[2], spot[3], false)
		if ok_c and r ~= 0 then
			ball.spot = spot
		end
	end
end

-- Laid on the ground in front of the player.
local function ball_place(p)
	local x, y, z = position(p)
	if x == nil then
		return
	end
	local h = heading(p)
	x, y = x - math.sin(h) * 0.7, y + math.cos(h) * 0.7
	ball_put(x, y, (ground_at(x, y, z) or z - 1.0) + BALL_R)
	call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ball.ent, true)
	call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ball.ent, true, true, false)
	call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", ball.ent, false)
	call("ENTITY::SET_ENTITY_DYNAMIC", "h,b->", ball.ent, true)
	log("ball: laid down")
	ball_step("down")
	if not ball_told then
		ball_told = true
		say("Ramasse la balle et lance-la : " .. NAME .. " te la rapporte.")
	end
end

-- The game lets the player pick the ball up and throw it by himself: this tells when he has it.
local function ball_in_hand(p)
	local hand = ask("string", "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_RIGHT_HAND", "h->h", p)
	if valid(hand) then
		if hand == ball.ent then
			return true
		end
		if model_of(hand) == string.upper(BALL_MODEL) then
			-- the game may put another one in his hand in place of ours
			log("ball: another one in his hand")
			ball.ent = hand
			return true
		end
	end
	return valid(ball.ent) and ask("boolean", "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", ball.ent, p) == true
end

-- True while he is busy with the ball: the rest of his day waits.
local function ball_tick(p, dt)
	local phase = ball.phase
	if phase == nil then
		return false
	end
	local d = st.dog
	if not valid(d) or not alive(d) or in_vehicle(p) then
		ball_drop()
		st.band, st.task_at = 0, -99.0
		return false
	end
	if phase == "make" then
		ball_make(p)
		return false
	end
	if phase == "held" and clock - ball.at <= 0.3 then
		return false -- just taken: nothing to do yet
	end
	if (phase == "down" or phase == "held" or phase == "fly") and clock - ball.at > 0.3 then
		local has = ball_in_hand(p)
		if has and phase ~= "held" then
			log("ball: picked up")
			if phase == "fly" then
				stand()
			end
			ball_step("held")
			return false
		elseif has then
			return false
		elseif phase == "held" and valid(ball.ent) then
			log("ball: out of his hand")
			ball_step("loose")
			return false
		end
	end
	if not valid(ball.ent) then
		log("ball: the game took it away")
		ball_drop()
		return false
	end
	local px, py = position(p)
	local dx, dy, dz = position(d)
	local bx, by, bz = position(ball.ent)
	if px == nil or dx == nil or bx == nil then
		return false
	end
	if phase == "place" then
		ball_place(p)
		return false
	elseif phase == "loose" then
		-- thrown, or only put down?
		if clock - ball.at < 0.25 then
			return false
		end
		local speed = ask("number", "ENTITY::GET_ENTITY_SPEED", "h->f32", ball.ent) or 0.0
		local gone = dist(px, py, bx, by)
		log(string.format("ball: %.1f m away at %.1f m/s", gone, speed))
		if gone < 1.5 and speed < 2.5 then
			ball_step("down")
			return false
		end
		if st.leash then
			ball.releash = true
			leash_drop()
		end
		st.stay, st.leash_back = false, false
		ball_step("fly")
		return true
	elseif phase == "down" then
		if dist(px, py, bx, by) > 30 then
			ball_drop()
		end
		return false
	elseif phase == "fly" then
		local since = clock - ball.at
		if since > 20 or bz < dz - 15 then
			log(string.format("ball: given up, %.1f m away", dist(dx, dy, bx, by)))
			say(NAME .. " n'a pas trouvé la balle. B pour en avoir une autre.")
			ball_drop()
			st.band, st.task_at = 0, -99.0
			return false
		end
		if since > 0.35 and clock - ball.task_at > 0.6 then
			ball.task_at = clock
			call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", d, ball.ent, -1, 0.4, 3.0)
		end
		if since > 0.8 and dist(dx, dy, bx, by) < 0.4 + st.height and math.abs(bz - dz) < 1.0 then
			log(string.format("ball: caught after %.1f s", since))
			call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", ball.ent, false)
			call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ball.ent, false, false, false)
			call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ball.ent, false)
			-- laid on the head bone first, to read that bone's own axes
			ball.head = first_bone(d, "dog head", { "SKEL_Head" })
			call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", ball.ent, d, ball.head,
				0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2)
			stand()
			ball_step("take")
		end
		return true
	elseif phase == "take" then
		if clock - ball.at < 0.12 then
			return true
		end
		local f, head = frame_of(ball.ent), bone_pos(d, ball.head)
		local jaw = bone_pos(d, first_bone(d, "dog jaw", { "FACIAL_C_Jaw" }))
		local m = { 0.0, 0.0, 0.0 }
		if f ~= nil and jaw ~= nil and head ~= nil then
			-- a little past the jaw's hinge, seen from the head
			local jx, jy, jz = to_local(f, jaw[1], jaw[2], jaw[3])
			local hx, hy, hz = to_local(f, head[1], head[2], head[3])
			local u = unit({ jx - hx, jy - hy, jz - hz })
			if u ~= nil then
				m = mix({ jx, jy, jz }, 1, u, st.height * 0.17, u, 0)
			end
		end
		call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", ball.ent, d, ball.head,
			m[1], m[2], m[3], 0.0, 0.0, 0.0, false, false, false, false, 2)
		call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ball.ent, true)
		ball_step("bring")
		return true
	end
	-- bring
	local gap = dist(px, py, dx, dy)
	if gap > 1.8 and clock - ball.at < 25 then
		if clock - ball.task_at > 0.8 then
			ball.task_at = clock
			call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", d, p, -1, 1.2, if gap > 5 then 3.0 else 2.0)
		end
		return true
	end
	local mx, my, mz = position(ball.ent)
	call("ENTITY::DETACH_ENTITY", "h,b,b->", ball.ent, false, false)
	local floor = ground_at(mx, my, mz)
	if floor ~= nil then
		ball_put(mx, my, floor + BALL_R)
	end
	-- left to the game's physics, so that the player can pick it up and throw it
	call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ball.ent, true, true, false)
	call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", ball.ent, false)
	stand()
	ball_step("down")
	if ball.releash then
		ball.releash, st.leash_back = nil, true
	end
	log("ball: brought back")
	return true
end

-- True on the frame a key goes down.
local held = {}
local function pressed(key)
	local fine, now = pcall(vise.input.is_down, key)
	now = fine and now == true
	local fresh = now and not held[key]
	held[key] = now
	return fresh
end
local contacts = {
	{ label = NAME .. " : viens / rentre", run = do_call },
	{ label = NAME .. " : reste / suis-moi", run = do_stay },
	{ label = NAME .. " : autre race", run = do_breed },
	{ label = NAME .. " : autre tenue", run = do_look },
	{ label = NAME .. " : laisse", run = do_leash },
	{ label = NAME .. " : laisse, autre main", run = do_side },
	{ label = NAME .. " : la balle", run = do_ball },
}
local contact_try = 5.0
local function contacts_tick(p)
	local g = vise.gameui
	if type(g) ~= "table" or type(g.phone_contact_add) ~= "function" or type(g.phone_contact_poll) ~= "function" then
		return
	end
	local adding = clock >= contact_try
	if adding then
		contact_try = clock + 5.0
	end
	for _, c in contacts do
		if c.id == nil then
			if adding then
				local ok, id = pcall(g.phone_contact_add, c.label, MOD)
				if ok and type(id) == "number" and id ~= 0 then
					c.id = id
				end
			end
		else
			local ok, hit = pcall(g.phone_contact_poll, c.id)
			if ok and type(hit) == "number" and hit ~= 0 then
				c.run(p)
			end
		end
	end
end

local function now_s()
	-- the game's own clock: it runs on through a script update and starts again with the game
	local ok, ms = call("MISC::GET_GAME_TIMER", "->i32")
	return if ok and type(ms) == "number" and ms > 0 then ms / 1000 else nil
end

local seen_at, seen_state = -99.0, nil

local ok_seen, last_seen = pcall(vise.storage.get, "seen")
if not ok_seen or type(last_seen) ~= "table" then
	last_seen = nil
end

-- Notes that he is out, for the next start of the script; the first time, reads the last note
-- (natives don't answer yet while the script loads).
local function note_out()
	if last_seen ~= nil then
		local now = now_s()
		if now == nil then
			return
		end
		local at, was = last_seen.at or 0, last_seen.state or 0
		last_seen = nil
		if was > 0 and now >= at and now - at < 45 and st.phase == "none" and st.lost_at == nil then
			st.lost_at = clock + 2
			st.leash_back = was == 2
		end
	end
	local state = if st.phase == "none" and st.lost_at == nil then 0 elseif st.leash or st.leash_back then 2 else 1
	if state == seen_state and (state == 0 or clock - seen_at < 10) then
		return
	end
	seen_at, seen_state = clock, state
	pcall(vise.storage.set, "seen", { at = now_s() or 0, state = state })
end

do
	local ok, out = pcall(vise.storage.get, "out")
	if ok and out == true then
		st.lost_at = 2.0
		local ok_l, on = pcall(vise.storage.get, "leash")
		st.leash_back = ok_l and on == true
	end
	pcall(vise.storage.set, "out", false)
end

vise.on_tick(function(dt)
	clock += dt
	local p = me()
	if p == nil then
		return
	end
	local k, j, u, l, n, b = pressed("K"), pressed("J"), pressed("U"), pressed("L"), pressed("N"), pressed("B")
	if k then
		local ok, away = pcall(vise.input.is_down, "SHIFT")
		if not (ok and away == true) then
			do_come(p)
		elseif st.phase == "here" then
			do_call(p)
		end
	elseif j then
		do_stay()
	elseif u then
		local ok, back = pcall(vise.input.is_down, "SHIFT")
		do_breed(p, if ok and back == true then -1 else 1)
	elseif n then
		local ok, other = pcall(vise.input.is_down, "SHIFT")
		if ok and other == true then
			do_side()
		else
			do_leash()
		end
	elseif b then
		do_ball(p)
	elseif l then
		local ok, back = pcall(vise.input.is_down, "SHIFT")
		do_look(p, if ok and back == true then -1 else 1)
	end
	contacts_tick(p)
	note_out()
	if st.swap_at ~= nil and clock >= st.swap_at then
		st.swap_at = nil
		if st.phase == "here" and st.car == nil and st.move == nil and not in_vehicle(p) then
			remove_dog()
			ask_dog(p)
		end
	end
	if st.lost_at ~= nil and st.phase == "none" and clock >= st.lost_at and not in_vehicle(p) then
		st.lost_at = nil
		log("bringing him back")
		ask_dog(p)
	end
	if st.phase == "coming" then
		order_tick()
	elseif st.phase == "here" then
		look_tick()
		never_me(p)
		if st.leash_back and st.outfit_on then
			st.leash_back = false
			do_leash()
		end
		local ok_b, busy = pcall(ball_tick, p, dt)
		if not ok_b then
			log("ball fault: " .. tostring(busy))
			pcall(ball_drop)
		end
		if not (ok_b and busy) then
			dog_tick(p)
		end
		if st.phase == "here" then
			-- a fault in the leash takes the leash away, not the dog
			local ok, why = pcall(leash_tick, p, dt)
			if not ok then
				log("leash fault: " .. tostring(why))
				pcall(leash_drop)
				st.leash = false
			end
		end
	end
end)

vise.on_unload(function()
	-- He was out: the next start of the script brings him back.
	pcall(vise.storage.set, "out", st.phase ~= "none")
	pcall(vise.storage.set, "leash", st.leash)
	remove_dog()
end)

log(MOD .. " " .. VERSION .. " loaded")

