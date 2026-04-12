local npcClass = {}
npcClass.__index = npcClass -- this will help the engine know where to look for the method if such method doesnt exist in our instance

local Janitor = require(game.ReplicatedStorage.modules.Janitor) --cleaner

local npcDataModule = require(game.ServerStorage.modules.npcData) -- data for the npc
local pathFinding = require(game.ServerStorage.modules.pathFinding) -- my own A* alogorithm

--functions (they could normally be modules so we can share it with other scripts)

--gets all the  corner of  the part
local function getPartCorners(part)
	local cframe = part.CFrame
	local size = part.Size * 0.5 
	local x, y, z = size.X, size.Y, size.Z

	local corners = { --this gets all the corner of a part (assuming its a cuboid  , ) for a non cuboid shape  hitbox or boundingbox will be used
		cframe * Vector3.new(x, y, z),
		cframe * Vector3.new(x, y, -z),
		cframe * Vector3.new(x, -y, z),
		cframe * Vector3.new(x, -y, -z),
		cframe * Vector3.new(-x, y, z),
		cframe * Vector3.new(-x, y, -z),
		cframe * Vector3.new(-x, -y, z),
		cframe * Vector3.new(-x, -y, -z),
	}

	return corners
end

--Line of sight
local function LOS(model1, model2, maxdis)
	--model1 will be always the observer and it will be the model itself

	--model2 could be a model or a part , if it is a model we will check all of its children
	local parts
	local pos = model1.Head.Position
	if model2.ClassName == "Model" then
		parts = model2:GetChildren()
	else
		parts = { [1] = model2 }
	end

	local filterDes = { model1 } -- this table will hold our filters , as roblox doesnt allow appending the filterTable directly

	local rayCastParams = RaycastParams.new()
	rayCastParams.FilterType = Enum.RaycastFilterType.Exclude
	rayCastParams.FilterDescendantsInstances = filterDes -- we filter out the observer from the raycast

	for i, bodyPart in parts do -- checks all the parts in the table
		if not bodyPart:IsA("BasePart") then
			continue
		end
		local corners = getPartCorners(bodyPart) -- gets all the corners of the part

		for i, point in corners do
			local startRay = pos -- the starting point of the ray

			local result -- raycasting from the observer to the point
			repeat
				result = workspace:Raycast(startRay, (point - startRay), rayCastParams) -- checking whether something is in the way
				if result then -- if something is in between
					table.insert(filterDes, result.Instance) -- we will add the new hit part into our filter , so we dont get the same part as our result
					rayCastParams.FilterDescendantsInstances = filterDes -- changing the filterDesc
				end
			until not result or result.Instance.Transparency == 0 -- until we find no result or the part which is in between is completely visible

			--logic is if the thing we hit can be seen through , the LOS doesn't get affected
			return result
		end
	end
end

--this will be our cone case
local function visionScan(model, Position, maxdis, angle)
	local head = model.Head --we will use the head as our point of view

	local base = head.Position
	local target = Position

	local maxcos = math.cos(angle * math.pi / 180) -- we use this to find the max cos value we can get  to confirm its on the vision Cone

	local basis = head.CFrame.LookVector --the direction npc is looking at

	local direction = target - base --the direction from target to base

	local dist = direction.Magnitude --the distance from target to base
	local unit = direction.Unit -- making the direction  a unit vector
	local dotpro = basis:Dot(unit) -- if the vectors arent unit , we will get result greater than 1 and less than 1 , which will mess up our angle logic

	if dotpro > maxcos and maxdis > dist then --if dotpro is greater than the max cos ,it means the angle of the dotpro is less than the angle of maxcos
		return true
	end
end

--constructor of our npc class
function npcClass.new(Type)
	--creating the npc object ,with janitor to clear up the data
	local npc = setmetatable({ _janitor = Janitor.new() }, npcClass)
	local npcData = npcDataModule[Type]

	local model = npcData.model:Clone() -- getting the model from the serverStorage and creating a clone for our npc
	model.Humanoid.WalkSpeed = npcData.speed
	model.Parent = workspace.mobs --mobs will hold all of our  hostile npc

	--properties for our npc object
	npc.id = model.Name :: string
	npc.type = Type :: string
	npc.model = model :: Model
	npc.hitbox = model:WaitForChild("Hitbox")
	npc.Humanoid = model:WaitForChild("Humanoid") :: Humanoid
	npc.HumanoidRootPart = model:WaitForChild("HumanoidRootPart") :: Part
	npc.target = nil :: Instance? -- using ? cuz it may as well be nil
	npc.isDead = false
	npc.state = "idle"
	npc.connections = {}
	npc.thinking = 0
	npc.idleTime = 0
	npc.lastTarget = nil
	npc.lastPath = nil
	npc.lastPathIndex = 0

	-- when npc dies , we will trigger the onDeath function
	npc.Humanoid.Died:Connect(function()
		npc:onDeath()
	end)

	return npc -- returning so we can use it in the called script
end

-- checking if the npc can see the enemy
function npcClass:canSeeEnemy(enemy)
	local npcData = npcDataModule[self.type] -- the npc data
	local maxdis = npcData.visionRange -- maxDistance the npc can see

	local result = LOS(self.model, enemy, maxdis) --using our LINEOFSIGHT function

	if result and result.Instance.Parent == enemy then --if raycast hit something and that something is one of the enemies part , then we can be sure there is nothing in between the blocking the view
		return true
	end
end

--checking if the player can see the position
function npcClass:canBeSeen(enemy, enemyVision, position)
	local part = self.hitbox:Clone() --I am cloning the npc's hitbox so we can  accurately calculate if the  position can be seen by the enemy

	local scan = visionScan(enemy, position + (Vector3.yAxis * (position.Y + part.Size.Y / 2)), 100, 65) --using our cone vision to scan the position, 100 is the max distance , 65 is the angle

	if not scan then
		return
	end -- if the position isnt even in the vision cone of the player , we will just end the function ,returing nil

	part.Weld:Destroy() --destroying the weld so moving the part wont affect our npc model
	part.Anchored = true
	part.Position = position + (Vector3.yAxis * (position.Y + part.Size.Y / 2))
	part.Parent = workspace

	local result = LOS(enemy, part, enemyVision) -- checking if the player has LOS with the point

	if result and result.Instance == part then -- if the  raycast didnt get interreupted , that implies the raycast will hit the hibox
		part:Destroy() --we dont have use for this
		return true
	end

	part:Destroy()
end

--Npc vision
function npcClass:visionScan(Position)
	local npcData = npcDataModule[self.type]
	local maxdis = npcData.visionRange

	local head = self.model:FindFirstChild("Head")
	if not head then
		return
	end

	return visionScan(self.model, Position, maxdis, npcData.visionAngle) -- checking if the enemy is within the vision cone of the npc
end

--checks if the player is making a sound , for this to work there is a set of server and local script working together to place the sound in a folder called soundFolder in the player
function npcClass:soundScan(enemy)
	local npcData = npcDataModule[self.type]
	local detectDis = npcData.hearRange

	if not enemy:FindFirstChild("Sound") then
		return
	end --incase the sound hasnt been created , we will just stop the function

	local blockage = 0 --no of walks between the enemy and the player
	local maxBlockage = 3 -- if there is already 3 wall between the player and npc , the sound will be too faint to be heared by the enemy

	local maxdis = (self.HumanoidRootPart.Position - enemy.HumanoidRootPart.Position).Magnitude

	local maxLoudness = 0 --the most loudest sound player is making rightnow
	for i, sound in enemy.Sound:GetChildren() do
		if not sound:IsA("NumberValue") then
			continue
		end -- using numberValue as the loudness of a sound is in decimals
		maxLoudness = math.max(maxLoudness, sound.Value) -- keeping the loudest sound
	end

	local filterList = { enemy, self.model } -- we are filtering the enemy and npc from the raycast
	local raycastParams = RaycastParams.new() -- raycast params
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.FilterDescendantsInstances = filterList

	local rayStart = self.model.HumanoidRootPart.Position --raycast start initally will be the npc's Position
	local rayEnd = enemy.HumanoidRootPart.Position -- the raycast end will be always the enemy's position

	for i = 0, maxBlockage do -- we will only check  till the maxblockage
		local result = workspace:Raycast(rayStart, (rayEnd - rayStart) , raycastParams) -- raycasting from the inital to the final positon

		if result then
			blockage += 1 -- if we got a hit , we will  add 1 to the blockage
			table.insert(filterList, result.Instance) -- we fitler the wall we just hit right now
			raycastParams.FilterDescendantsInstances = filterList
			rayStart = result.Position -- this will become our new rayStart
		else
			break
		end
	end

	
	local currDetectDis = (maxLoudness*detectDis/10)*((maxBlockage-blockage/maxBlockage) ) --calculating the distance the npc can hear the player
	
	if currDetectDis >= detectDis then --if the sound can be heard far away  from the detectDis , that means the enemy can hear the player
		return true
	end
end

--state Machine(setting the state)
function npcClass:setState(state)
	if self.state == state then
		return
	end -- if the state is already the same , we will not do anything
	if self.states[self.state].exit then -- if the current state has a exit function we will call it (these functions are held in the child classes)
		self.states[self.state].exit(self)
	end

	self.state = state -- changing our npc's state to the current state

	if self.states[self.state].enter then --if there is a enter state function , we call it
		self.states[self.state].enter(self)
	end
end

--wandering around the map randomly
function npcClass:wander()
	local npcData = npcDataModule[self.type]
	local wanderDistance = npcData.wanderingDistance

	--getting the random coordinates (x,z)
	local x = math.random(math.round(wanderDistance / 2), wanderDistance) * (-1) ^ (math.random(0, 1))
	local z = math.random(math.round(wanderDistance / 2), wanderDistance) * (-1) ^ (math.random(0, 1))

	-- the actual position the npc will walk to
	local wanderPosition = self.HumanoidRootPart.Position + Vector3.new(x, 0, z)

	self:makePath(wanderPosition) -- making a path to the wander Position
end

--Scanning nearby player
function npcClass:playerScan()
	local target
	for i, player in game.Players:GetPlayers() do -- going through players one by one  ,but meaningless as the system rightnow is made for singular player
		local enemy = player.Character

		if not enemy then
			continue
		end --if the character isnt loaded yet , we will skip that player

		if self:visionScan(enemy.HumanoidRootPart.Position) then --checking if the player is within the vision of the npc
			if self:canSeeEnemy(enemy) then -- making sure there is nothing in between the player and the enemy
				target = enemy
			end
		end

		if self:soundScan(enemy) then -- seeing if the npc can hear the player
			target = enemy
		end
	end

	return target
end

--making the npc move
function npcClass:move()
	if not self.moving then
		return
	end -- if the npc couldnt move due to any reason or the movmenet is complete , we stop the moving

	if not self.path or not self.path[self.currIndex] then -- checking if the path exists and there are more waypoints in the path
		self.moving = false -- moving is done
		return
	end

	if (self.path[self.currIndex] - self.HumanoidRootPart.Position).Magnitude < 2 then -- if the distance between the next point and the player is small , we will move to the nextpoint directly so we will avoid stu
		if #self.path == self.currIndex then -- if the currIndex is already at the end of the path , we will stop moving
			self.Humanoid:MoveTo(self.HumanoidRootPart.Position) -- to stop the enemy from moving

			self.moving = false --movement is also done
			self.currIndex = 2 -- we skip index 1 as the index 1 is the point where the enemy is already at
			return
		end

		self.currIndex += 1 --increasing the value of currIndex , thus  moving the waypoint

		local waypoint = self.path[self.currIndex] -- current waypoint
		self.Humanoid.WalkToPoint = waypoint --moving to the waypoint,avoiding moveto cuz it will stop the motion after 8 seconds
	end
end

--making path for the npc
function npcClass:makePath(goalPos)
	local start = self.HumanoidRootPart.Position -- the position of the npc will be our starting point

	local npcData = npcDataModule[self.type]
	local modifer = { --modifer for pathfinding
		stalker = npcData.stalking, -- makes the enemy approch player from behind whenever possible
		npc = self, --senidng the npc itself
	}

	self.path = pathFinding.findPath(start, goalPos, modifer) -- finding the path and then storing it
	if not self.path or #self.path == 1 then
		return
	end -- if there was no path  or the path is too short we will just end the function
	self.lastSavedPosition = goalPos -- this will be the lastPosition the npc was going to
	self.currIndex = 2 -- skipping the first index as it will be just the npc's position

	self.Humanoid.WalkToPoint = self.path[self.currIndex]
	--self.Humanoid:MoveTo() -- making the npc move to the 2nd currIndex

	self.moving = true -- setting it to true so we can know the npc is on the movement
end

--makign the npc follow the enemy
function npcClass:follow(target)
	--self.target = target -- setting the target
	local goalPos = target.HumanoidRootPart.Position --this will be the goal of our pathfinding

	if not self.lastSavedPosition or (self.lastSavedPosition - goalPos).Magnitude > 1 then -- if there was no path before or the player has moved away from its position  , we create a path
		self:makePath(goalPos) -- making the path to the goalPosition
	end
end

--triggered when the npc dies
function npcClass:onDeath()
	self.isDead = true -- setting the property to be death
	coroutine.wrap(
		function() --- making a seperate thread so the script wont hold other things , if it was triggered by somewhere else
			task.wait(3) --waiting for the dead animation and other stuff to complete
			npcClass:Destroy() -- destroying our class
		end
	)()
end

--deconstructor
function npcClass:Destroy()
	--I am using janior to clean up the npc effectively
	local janitor = self._janitor
	if janitor then
		janitor:Destroy() 
		self._janitor = nil  
	end
end

return npcClass
