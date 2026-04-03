-- Tracks for loading and unloading trains
-- Copyright (C) 2017 Gabriel Pérez-Cerezo <gabriel@gpcf.eu>
-- Modified 2026 by Maverick2797 from standalone _train_track to registration api
-- Remote storage linking 2026 by Maverick2797


--[[
TODO: GLOBALSTEP UPDATE	
 - collect cargo track positions after_place to ndb
	 - lbm to add previously placed ones too?
	 - must also remove from ndb when destroyed/dug
 - on_globalstep() loop through all cargo tracks
 	- run current load_wagon_on_timer() sans area load check
--]]
advtrains.cargo = {}

advtrains.cargo.linking_players = {}
advtrains.cargo.max_range = tonumber(minetest.settings:get("advtrains_cargo_track_range")) or 10
advtrains.cargo.linking_timeout = tonumber(minetest.settings:get("advtrains_cargo_track_linking_timeout")) or 20

function advtrains.cargo.get_far_node(pos)
	local node = minetest.get_node(pos)
	if node.name == "ignore" then
		minetest.get_voxel_manip():read_from_map(pos, pos)
		node = minetest.get_node(pos)
	end
	return node
end

function advtrains.cargo.get_bound_inv(track_pos) -- TODO: need to modify this to allow non-chest inventories?
	local track_meta = minetest.get_meta(track_pos)
	local chest_pos = minetest.string_to_pos(track_meta:get_string("chest_pos"))
	if not chest_pos then --fallback to looking directly under the track for backwards compatability
		chest_pos = {x=track_pos.x, y=track_pos.y-1, z=track_pos.z}
	end
	local chest = advtrains.cargo.get_far_node(chest_pos)
	if not string.match(chest.name, "chest") then
		atprint("Attempted to check chest at "..minetest.pos_to_string(chest_pos).." from "..minetest.pos_to_string(track_pos))
		return false
	end
	return minetest.get_inventory({type="node", pos=chest_pos})
end

function advtrains.cargo.show_fc_formspec(pos,player)
	local pname = player:get_player_name()
	if advtrains.is_protected(pos,pname) then
		minetest.chat_send_player(pname, "Position is protected!")
		return
	end
	
	local meta = minetest.get_meta(pos)
	local fc = track_meta:get_string("fc") or ""
	local chest_pos = track_meta:get_string("chest_pos")
	if not chest_pos then chest_pos = minetest.pos_to_string({x = pos.x, y = pos.y-1, z = pos.z}) end
	local form = "formspec_version[6]" ..
	"size[10.5,5.5]" ..
	"label[0.5,0.5;Advtrains Loading/Unloading Track]" ..
	"label[0.5,1.3;Set the code to match against the wagon's freight code]" ..
	"label[0.5,1.8;A blank field matches to all wagons (default)]" ..
	"label[0.5,2.3;Use code # to disable the track section]" ..
	"label[0.5,3.1;Current Chest Pos: " .. chest_pos .. "]"..
	"field[0.5,4.2;4,1;fc;FC;" .. minetest.formspec_escape(tostring(fc)) .. "]" ..
	"button[7.2,4.2;3,1;bind_chest;Link To Chest]" ..
	"button[4.9,4.2;2,1;save;Submit]"

	minetest.show_formspec(pname, "at_load_unload_"..advtrains.encode_pos(pos), form)
end

minetest.register_on_player_receive_fields(function(player, formname, fields)
	local pname = player:get_player_name()
	local pe = string.match(formname, "^at_load_unload_(............)$")
	local pos = advtrains.decode_pos(pe)
	if pos then
		if minetest.is_protected(pos, pname) then
			minetest.chat_send_player(pname, "Position is protected!")
			return
		end
		if fields.bind_chest then
			minetest.chat_send_player(pname, string.format(
				"Punch a chest within %sm to link it to this track. Punch anything else to cancel. Linking will timeout in %ss",
				advtrains.cargo.max_range,
				advtrains.cargo.linking_timeout
				)
			)
			advtrains.cargo.linking_players[pname] = {pos = pos, expires = minetest.get_gametime()+advtrains.cargo.linking_timeout}
			minetest.after(advtrains.cargo.linking_timeout, function() --expire the linking entry after a set time
				local entry = advtrains.cargo.linking_players[pname]
				if entry and minetest.get_gametime() >= entry.expires then
					advtrains.cargo.linking_players[pname] = nil
					minetest.chat_send_player(pname, "Cargo track linking timed out")
				end
			end)
			minetest.close_formspec(pname, formname)
			return
		end
		if fields.save then
			minetest.get_meta(pos):set_string("fc",tostring(fields.fc))
			minetest.chat_send_player(pname,"Freight code set: "..tostring(fields.fc))
			advtrains.cargo.show_fc_formspec(pos,player)
		end
	end
end)

minetest.register_on_punchnode(function(punch_pos,node,player,pointed_thing)
	local pname = player:get_player_name()
	if not advtrains.cargo.linking_players[pname] then return end
	if advtrains.is_protected(punch_pos, pname) then
		minetest.chat_send_player(pname, "This position is protected!")
		return
	end
	if not string.match(node.name,"chest") then --TODO need to modify this to allow non-chest inventories
		minetest.chat_send_player(pname, "Cargo track linking cancelled.")
		advtrains.cargo.linking_players[pname] = nil
		return
	end
	local track_pos = advtrains.cargo.linking_players[pname].pos
	if track_pos then
		if vector.distance(punch_pos,track_pos) > advtrains.cargo.max_range then
			minetest.chat_send_player(pname,"This chest is too far away to link!")
			return
		end
		local track_meta = minetest.get_meta(track_pos)
		track_meta:set_string("chest_pos", minetest.pos_to_string(punch_pos))
		minetest.chat_send_player(pname,string.format(
			"Cargo Track at %s linked to chest at %s",
			minetest.pos_to_string(track_pos),
			minetest.pos_to_string(punch_pos)
		))
		advtrains.cargo.linking_players[pname] = nil
		return
	end

end)

minetest.register_on_leaveplayer(function(playerRef, timed_out)
	local pname = playerRef:get_player_name()
	if not pname then return end
	advtrains.cargo.linking_players[pname] = nil
end)

function advtrains.cargo.load_wagon(wagon_id, node_inv, track_fc, unload)
	if not wagon_id or not advtrains.wagons[wagon_id] then return false end
	local inv_modified = false
	local w_inv=minetest.get_inventory({type="detached", name="advtrains_wgn_"..wagon_id})
	if w_inv and w_inv:get_list("box") then
	
		local wagon_data = advtrains.wagons[wagon_id]
		local wagon_fc
		if wagon_data.fc then
			if not wagon_data.fcind then wagon_data.fcind = 1 end
			wagon_fc = tostring(wagon_data.fc[wagon_data.fcind] or "")
		end
		
		if track_fc == "" or wagon_fc == track_fc then
			if unload then -- wagon to chest
				for _, item in ipairs(w_inv:get_list("box")) do
					if node_inv:get_list("main") and node_inv:room_for_item("main", item)  then
						w_inv:remove_item("box", item)
						node_inv:add_item("main", item)
						if item.name ~= "" then inv_modified = true end
					end
				end
			else -- chest to wagon
				for _, item in ipairs(node_inv:get_list("main")) do
					if w_inv:get_list("box") and w_inv:room_for_item("box", item)  then
						w_inv:add_item("box", item)
						node_inv:remove_item("main", item)
						if item.name ~= "" then inv_modified = true end
					end
				end
			end
		end
	end
	return inv_modified
end

function advtrains.cargo.load_entire_train(pos, train_id, unload) -- flood load when not in an active area
	if advtrains.is_node_loaded(pos) then -- leave the loading to the nodetimer if area is loaded
		return 
	end
	local train=advtrains.trains[train_id]
	local track_fc = minetest.get_meta(pos):get_string("fc") or ""
	if track_fc == "#" then
		--track section is disabled
		return
	end
	local node_inv = advtrains.cargo.get_bound_inv(pos)
	if node_inv and train.velocity <= 2 then
		for _, wagon_id in ipairs(train.trainparts) do
			advtrains.cargo.load_wagon(wagon_id, node_inv, track_fc, unload)
		end
	end
end

function advtrains.cargo.load_wagon_on_timer(pos, unload) -- loading ramp when in an active area
	if not advtrains.is_node_loaded(pos) then -- leave the loading for the flood load function. we're out of area
		return true -- reset the nodetimer until the node is loaded again
	end
	local tid, tidx = advtrains.get_train_at_pos(pos)
	if not tid or tid == "" then
		return true
	end -- no train to load.

	local train = advtrains.trains[tid]
	local track_fc = minetest.get_meta(pos):get_string("fc") or ""
	if track_fc == "#" then
		--track section is disabled
		return true
	end
	local node_inv = advtrains.cargo.get_bound_inv(pos)
	if node_inv and train.velocity <= 2 then
		local _, wagon_id, wagon_data = advtrains.get_wagon_at_index(tid, tidx)
		if wagon_id then
			local inv_modified = advtrains.cargo.load_wagon(wagon_id, node_inv, track_fc, unload)
			if inv_modified then
				if advtrains.wagon_prototypes[advtrains.get_wagon_prototype(wagon_data)].set_textures then
					local wagon_object = advtrains.wagon_objects[wagon_id]
					if wagon_object and wagon_data then
						local ent = wagon_object:get_luaentity()
						if ent and ent.set_textures then
							ent:set_textures(wagon_data)
						end
					end
				end
			end
		end
	end
	return true
end

local nodetimer_interval = tonumber(minetest.settings:get("advtrains_cargo_track_timer")) or 1
function advtrains.cargo.start_nodetimer(pos)
	local timer = minetest.get_node_timer(pos)
	timer:start(nodetimer_interval)
end

function advtrains.cargo.register_cargo_track(tracktype, def, preset)
	advtrains.register_tracks(tracktype, {
		nodename_prefix=def.nodename_prefix.."_unload",
		texture_prefix=def.texture_prefix.."_unload",
		models_prefix=def.models_prefix,
		models_suffix=def.models_suffix,
		shared_texture=def.shared_texture.."_unload.png",
		description=def.description.unloading or S("Cargo Unloading Track"),
		suitable_substrate = def.suitable_substrate,
		formats={},
		get_additional_definiton = function(def, preset, suffix, rotation)
			local adef = {
				after_dig_node=function(pos)
					advtrains.invalidate_all_paths()
					advtrains.ndb.clear(pos)
				end,
				on_rightclick = function(pos, node, player)
					advtrains.cargo.show_fc_formspec(pos, player)
				end,
				after_place_node = function(pos)
					advtrains.ndb.update(pos)
					advtrains.cargo.start_nodetimer(pos)
					local meta = minetest.get_meta(pos)
					meta:set_string("chest_pos",minetest.pos_to_string({x=pos.x, y=pos.y-1, z=pos.z}))
				end,
				on_timer = function(pos)
					return advtrains.cargo.load_wagon_on_timer(pos, true)
				end,
				advtrains = {
					on_train_enter = function(pos, train_id)
						advtrains.cargo.load_entire_train(pos, train_id, true)
					end,
				},
			}
			if def.get_additional_definition then
				adef = advtrains.merge_table(adef, def.get_additional_definition())
			end
			return adef
		end
		}, advtrains.trackpresets.t_30deg_straightonly)

	advtrains.register_tracks(tracktype, {
		nodename_prefix=def.nodename_prefix.."_load",
		texture_prefix=def.texture_prefix.."_load",
		models_prefix=def.models_prefix,
		models_suffix=def.models_suffix,
		shared_texture=def.shared_texture.."_load.png",
		description=def.description.loading or S("Cargo Loading Track"),
		suitable_substrate = def.suitable_substrate,
		formats={},
		get_additional_definiton = function(def, preset, suffix, rotation)
			local adef = {
				after_dig_node=function(pos)
					advtrains.invalidate_all_paths()
					advtrains.ndb.clear(pos)
				end,
				on_rightclick = function(pos, node, player)
					advtrains.cargo.show_fc_formspec(pos, player)
				end,
				after_place_node = function(pos)
					advtrains.ndb.update(pos)
					advtrains.cargo.start_nodetimer(pos)
					local meta = minetest.get_meta(pos)
					meta:set_string("chest_pos",minetest.pos_to_string({x=pos.x, y=pos.y-1, z=pos.z}))
				end,
				on_timer = function(pos)
					return advtrains.cargo.load_wagon_on_timer(pos, false)
				end,
				advtrains = {
					on_train_enter = function(pos, train_id)
						advtrains.cargo.load_entire_train(pos, train_id, false)
					end,
				},
			}
			if def.get_additional_definition then
				adef = advtrains.merge_table(adef, def.get_additional_definition())
			end
			return adef
		end
		}, advtrains.trackpresets.t_30deg_straightonly)

	if def.circular_crafting then
		minetest.register_craft({
			type = "shapeless",
			output = def.nodename_prefix.."_unload_placer",
			recipe = {def.nodename_prefix.."_load_placer"}
		})
		minetest.register_craft({
			type = "shapeless",
			output = def.nodename_prefix.."_load_placer",
			recipe = {def.nodename_prefix.."_unload_placer"}
		})
	end
end