local npcClass = {}
npcClass.__index = npcClass

local Janitor = require(game.ReplicatedStorage.modules.Janitor) --cleaner

local npcDataModule = require(game.ServerStorage.modules.npcData) -- data for the npc
local pathFinding = require(game.ServerStorage.modules.pathFinding) -- my own A* alogorithm

--functions (they could normally be modules so we can share it with other scripts)

--gets all the  corner of  the part
local function getPartCorners(part)
	local cframe = part.CFrame
	local size = part.Size * 0.5
	local x, y, z = size.X, size.Y, size.Z

	local corners = {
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

	local rayCastParams = RaycastParams.new()
	rayCastParams.FilterType = Enum.RaycastFilterType.Exclude
	rayCastParams.FilterDescendantsInstances = { model1 } -- we filter out the observer from the raycast

	for i, bodyPart in parts do -- checks all the parts in the table
		if not bodyPart:IsA("BasePart") then
			continue
		end
		local corners = getPartCorners(bodyPart) -- gets all the corners of the part
		for i, point in corners do
			local dir = (point - pos).Unit --distance between the point and the observer
			local result = workspace:Raycast(pos, dir * maxdis, rayCastParams) -- raycasting from the observer to the point
			return result
		end
	end
end

local function visionScan(model, Position, maxdis, angle)
	local head = model.Head --we will use the head as our point of view

	local base = head.Position
	local target = Position

	local maxcos = math.cos(angle * math.pi / 180) -- we use this to find the max cos value we can get  to confirm its on the vision Cone

	local basis = head.CFrame.LookVector --the direction npc is looking at

	local direction = target - base --the direction from target to base

	local dist = direction.Magnitude --the distance from target to base
	local unit = direction.Unit -- making the direction  a unit vector
	local dotpro = basis:Dot(unit) -- getting the dot product

	if dotpro > maxcos and maxdis > dist then --if dotpro is greater than the max cos ,it means the angle of the dotpro is less than the angle of maxcos
		return true
	end
end

--constructor
function npcClass.new(Type)
	--creating the npc object ,with janitor to clear up the data
	local npc = setmetatable({ _janitor = Janitor.new() }, npcClass)

	local model = npcDataModule[Type].model:Clone() -- creating the model  for our npc object
	model.Parent = workspace.mobs

	--properties for our npc object
	npc.id = model.Name :: string
	npc.type = Type :: string
	npc.model = model :: Model
	npc.hitbox = model:WaitForChild("Hitbox")
	npc.Humanoid = model:WaitForChild("Humanoid") :: Humanoid
	npc.HumanoidRootPart = model:WaitForChild("HumanoidRootPart") :: Part
	npc.target = nil :: Instance? -- using ? cuz it may as well be nil
	npc.isDead = false
	npc.state = "Idle"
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

	if result and result.Instance.Parent == enemy then --if raycast hit something and that something is one of the enemies part
		return true
	end
end

--checking if the player can see the position
function npcClass:canBeSeen(enemy, enemyVision, position)
	local part = self.hitbox:Clone() --I am cloning the npc's hitbox so we can  accurately calculate if the  position can be seen by the enemy

	local scan = visionScan(enemy, position + (Vector3.yAxis * (position.Y + part.Size.Y / 2)), 100, 65)

	if not scan then
		return
	end

	part.Weld:Destroy()
	part.Anchored = true
	part.Position = position + (Vector3.yAxis * (position.Y + part.Size.Y / 2))
	part.Parent = workspace

	local result = LOS(enemy, part, enemyVision)

	if result and result.Instance == part then
		part:Destroy()
		return true
	end

	part:Destroy()
end

--cone cast
function npcClass:visionScan(Position)
	local npcData = npcDataModule[self.type]
	local maxdis = npcData.visionRange

	if maxdis == 0 then
		return
	end

	local head = self.model:FindFirstChild("Head")
	if not head then
		return
	end

	return visionScan(self.model, Position, maxdis, npcData.visionAngle) -- calling the visionScan function  and returing its value(true or false)
end

--checks if the player is making a sound , for this to work there is a set of server and local script working together to place the sound in a folder called soundFolder in the player
function npcClass:soundScan(enemy)
	local npcData = npcDataModule[self.type]
	local detectDis = npcData.hearRange

	if detectDis == 0 then
		return
	end

	if not enemy:FindFirstChild("Sound") then
		return
	end

	local blockage = 0 --no of walks between the plya
	local maxBlockage = 3

	local maxdis = (self.HumanoidRootPart.Position - enemy.HumanoidRootPart.Position).Magnitude

	local maxLoudness = 0 --the most loudest sound player is making rn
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

	for i = 0, maxBlockage do -- we will only detect till the maxblockage
		local result = workspace:Raycast(rayStart, (rayEnd - rayStart) * maxdis, raycastParams) -- raycasting from the inital to the final positon

		if result then
			blockage += 1 -- if we got a hit , we will  add 1 to the blockage
			table.insert(filterList, result.Instance)
			raycastParams.FilterDescendantsInstances = filterList
			rayStart = result.Position -- this will become our new rayStart
		else
			break
		end
	end

	local currDetectDis = (maxLoudness * detectDis / 10) * ((maxBlockage - blockage / maxBlockage) * 100) --calculating the distance the npc can hear the player

	if currDetectDis >= detectDis then --if the sound can be heard far away  from the detectDis , that means the enemy can hear the player
		print("Deteced by sound")
		return true
	end
end

function npcClass:idle()
	if self.target then
		return
	end

	local npcData = npcDataModule[self.type]
	local wanderDistance = npcData.wanderingDistance

	if wanderDistance == 0 then
		return
	end

	self.state = "Idle"

	local wanderPosition = self.HumanoidRootPart.Position
		+ Vector3.new(math.random(-wanderDistance, wanderDistance), 0, math.random(-wanderDistance, wanderDistance))

	self:makePath(wanderPosition) -- moving the npc to the wanderPosition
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
			print("IN VISION")
			if self:canSeeEnemy(enemy) then -- making sure there is nothing in between the player and the enemy
				print(" CAN SEE")
				target = enemy
			end
		end

		if self:soundScan(enemy) then -- seeing if the player is within the
			print("CAN HEAR SOUNDDDDD")
			target = enemy
		end
	end

	if not target then --checking if the npc saw  or heard the playe
		print("NO Target")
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
			print("self.path IS DONE")
			self.moving = false --movement is also done
			self.currIndex = 2 -- we skip index 1 as the index 1 is the point where the enemy is already at
			return
		end

		self.currIndex += 1 --increasing the value of currIndex , thus  moving the waypoint

		print(#self.path)
		print(self.currIndex)

		local waypoint = self.path[self.currIndex] -- current waypoint
		self.Humanoid:MoveTo(waypoint) --moving to the waypoint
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

	self.Humanoid:MoveTo(self.path[self.currIndex]) -- making the npc move to the 2nd currIndex

	self.moving = true -- setting it to true so we can know the npc is on the movement
end

--makign the npc follow the enemy
function npcClass:follow(target)
	self.target = target -- setting the target
	local goalPos = target.HumanoidRootPart.Position --this will be the goal of our pathfinding

	if not self.lastSavedPosition or (self.lastSavedPosition - goalPos).Magnitude > 1 then -- if there was no path before or the player has moved away from its position  , we create a path
		print("MOVING")
		self.state = "Follow" -- setting state to follow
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
