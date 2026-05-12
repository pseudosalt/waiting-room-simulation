-- Waiting Room Simulator (LÖVE2D)
-- This is a scaffold with core gameplay loop:
-- - Enter room
-- - Take a number
-- - Wait for call
-- - Move to assigned booth (4 booths)
-- - Win when reaching booth; later you can extend to upgrades/prizes.

local lg = love.graphics
local lk = love.keyboard

-- ---------- Utility ----------
local function clamp(x, a, b)
  if x < a then return a end
  if x > b then return b end
  return x
end

local function dist2(ax, ay, bx, by)
  local dx, dy = ax - bx, ay - by
  return dx * dx + dy * dy
end

local function easeToward(x, target, maxDelta)
  if x < target then
    return math.min(target, x + maxDelta)
  else
    return math.max(target, x - maxDelta)
  end
end

-- ---------- Game Config ----------
local W, H = 960, 540

-- Player movement
local PLAYER_SPEED = 140
local PLAYER_RADIUS = 10

-- Layout
local roomLeft = 40
local roomRight = W - 40
local roomTop = 40
local roomBottom = H - 40

local dispenserX, dispenserY = 180, 280
local dispenserRadius = 26

local callBoardX, callBoardY = 520, 90

local boothY = 420
local boothXs = { 330, 450, 570, 690 }
local boothRadius = 46

-- Visual states / UI
local font

-- NPC/Simulation tuning
local NPC_RADIUS = 8
local NPC_SPEED = 95
local NPC_SPAWN_MIN = 3
local NPC_SPAWN_MAX = 15
local NPC_NEW_ARRIVAL_MIN = 3
local NPC_NEW_ARRIVAL_MAX = 5


-- ---------- State Machine ----------
local Game = {}
Game.__index = Game

function Game:new()
  local g = setmetatable({}, self)


  g.mode = "intro" -- intro|ready|waiting|called|won

  g.money = 0 -- placeholder
  g.canMove = false

  -- queue/number system
  g.nextNumber = 1
  g.currentCalling = nil -- number being called
  g.calledForNumber = nil

  -- Player
  g.player = {
    x = W * 0.25,
    y = H - 90,
    targetX = nil,
    targetY = nil,
    animT = 0,
    reachedBooth = nil
  }

  -- Booths
  g.booths = {}
  for i = 1, 4 do
    g.booths[i] = {
      id = i,
      x = boothXs[i],
      y = boothY,
      busy = false,
      assignedNumber = nil
    }
  end

  -- Non-player entities (NPCs)
  g.npcs = {}
  g.maxNPCs = 6 -- placeholder; later tie to upgrades

  -- Queueing/calling simulation
  g.callTimer = 0
  g.nextCallDelay = 2.5 -- randomized per call
  g.queue = {} -- store taken numbers; order of arrival


  -- Win feedback
  g.winTimer = 0

  return g
end

function Game:resetForNewRun()
  self.mode = "ready"
  self.canMove = true
  self.nextNumber = 1
  self.currentCalling = nil
  self.calledForNumber = nil
  self.queue = {}

  self.npcs = {}
  self:spawnNPCs()


  self.player.x, self.player.y = W * 0.25, H - 90

  self.player.reachedBooth = nil

  for i = 1, 4 do
    self.booths[i].busy = false
    self.booths[i].assignedNumber = nil
  end

  self.callTimer = 0
  self.winTimer = 0
end

function Game:takeNumber()
  if self.mode ~= "ready" then return end

  -- Randomize drawn number (instead of sequential).
  -- Make sure it's never already in the queue to keep the UI readable.
  local number
  -- This is the max value we can draw from; higher for early chaos.
  local drawMax = math.max(10, self.nextNumber + 25)

  local attempts = 0
  repeat
    attempts = attempts + 1
    number = love.math.random(1, self.nextNumber + 20)
  until attempts > 20 or (function()
    for _, n in ipairs(self.queue) do
      if n == number then return false end
    end
    return true
  end)()

  table.insert(self.queue, number)
  self.nextNumber = math.max(self.nextNumber + 1, number + 1)


  self.mode = "waiting"
  self.canMove = true
  -- If nobody is calling, start calling soon
  if not self.currentCalling then
    self.currentCalling = number
  end
end

function Game:spawnNPCs()
  -- Create initial NPCs that are already waiting for a number.
  local count = love.math.random(NPC_SPAWN_MIN, NPC_SPAWN_MAX)

  -- Spawn positions: around the waiting area.
  local function randWaitingPos()
    -- avoid dispenser and booths roughly by choosing x in [roomLeft+60, roomRight-250]
    local x = love.math.random(roomLeft + 60, roomRight - 180)
    local y = love.math.random(roomTop + 120, boothY - 80)
    return x, y
  end

  for i = 1, count do
    local x, y = randWaitingPos()
    table.insert(self.npcs, {
      id = i,
      x = x,
      y = y,
      number = love.math.random(1, 50), -- placeholder; will be remapped/used on call
      busy = false,
      reachedBooth = false,
      targetBoothId = nil,
    })
  end

  -- Also add a few more while the player is waiting (handled in update).
  self._npcNextArrivalIn = love.math.random(2, 4)
end

function Game:ensureNPCNumbersExist()
  -- Ensure NPC numbers are within a reasonable range of upcoming calls.
  if not self.currentCalling and #self.queue == 0 then return end

  -- Keep NPCs from having absurdly large numbers by clamping to nextNumber+something.
  local maxN = self.nextNumber + 12
  for _, npc in ipairs(self.npcs) do
    if npc.number < 1 then npc.number = 1 end
    if npc.number > maxN then npc.number = love.math.random(1, maxN) end
  end
end

function Game:maybeSpawnMoreNPCs(dt)
  if self.mode ~= "waiting" and self.mode ~= "called" then return end
  if self.npcs == nil then return end

  self._npcNextArrivalIn = self._npcNextArrivalIn - dt
  if self._npcNextArrivalIn <= 0 then
    -- Spawn 3-5 more NPCs
    local toAdd = love.math.random(NPC_NEW_ARRIVAL_MIN, NPC_NEW_ARRIVAL_MAX)

    local function randWaitingPos()
      local x = love.math.random(roomLeft + 60, roomRight - 180)
      local y = love.math.random(roomTop + 120, boothY - 80)
      return x, y
    end

    for i = 1, toAdd do
      if #self.npcs < 30 then
        local x, y = randWaitingPos()
        table.insert(self.npcs, {
          id = (#self.npcs) + 1,
          x = x,
          y = y,
          number = love.math.random(1, self.nextNumber + 12),
          busy = false,
          reachedBooth = false,
          targetBoothId = nil,
        })
      end
    end

    self._npcNextArrivalIn = love.math.random(2, 4)
  end
end

function Game:updateNPCs(dt)
  if not self.npcs then return end

  -- NPC movement/behavior is tied to the same called number/booth assignment logic.
  -- When their number is called, they get assigned a free booth and move to it.

  if self.mode == "waiting" or self.mode == "called" then
    self:ensureNPCNumbersExist()
    self:maybeSpawnMoreNPCs(dt)
  end

  if self.mode ~= "called" and self.mode ~= "waiting" then
    return
  end

  for _, npc in ipairs(self.npcs) do
    if not npc.reachedBooth then
      if self.calledForNumber and npc.number == self.calledForNumber then
        -- If not already assigned, claim a free booth and head there.
        if npc.targetBoothId == nil then
          local booth = self:pickBoothForNumber(npc.number)
          if booth then
            npc.targetBoothId = booth.id
          end
        end

        if npc.targetBoothId ~= nil then
          local b = self.booths[npc.targetBoothId]
          if b then
            -- Move toward booth
            local dx, dy = b.x - npc.x, b.y - npc.y
            local d = math.sqrt(dx * dx + dy * dy)
            if d < (boothRadius - 8) then
              npc.reachedBooth = true
              npc.busy = false
            else
              local mag = d > 0 and d or 1
              npc.x = clamp(npc.x + (dx / mag) * NPC_SPEED * dt, roomLeft, roomRight)
              npc.y = clamp(npc.y + (dy / mag) * NPC_SPEED * dt, roomTop, roomBottom)
            end
          end
        end
      end
    end
  end
end

function Game:pickBoothForNumber(number)

  -- Find a free booth; if none free, pick first (will still prevent win until it becomes assigned)
  for i = 1, 4 do
    local b = self.booths[i]
    if not b.busy then
      b.busy = true
      b.assignedNumber = number
      return b
    end
  end
  return nil
end

function Game:updateQueueCalling(dt)
  -- Randomize next call delay when the first take happens.
  if self.mode == "waiting" and self.currentCalling ~= nil and (self._callDelay == nil) then
    self._callDelay = love.math.random(6, 12)
    self.callTimer = 0
  end

  if self.mode == "waiting" then

    -- Start calling after some delay from first take.
    -- We simulate that once currentCalling exists, we wait then call it.
    self.callTimer = self.callTimer + dt

    -- Call cadence: every 4 seconds, move to next number if available.
    if self.callTimer >= 4.0 then
      self.callTimer = 0

      if self.currentCalling == nil then
        -- nothing
        return
      end

      -- Announce called for this number
      self.calledForNumber = self.currentCalling

      -- Assign booth for that number
      local booth = self:pickBoothForNumber(self.calledForNumber)
      if booth then
        self.mode = "called"
      else
        -- no booth free; still mark called number but player should wait until a booth is assigned.
        self.mode = "called"
      end

      
      -- Remove called number from queue
      local newQueue = {}
      local removed = false
      for _, n in ipairs(self.queue) do
        if not removed and n == self.calledForNumber then
          removed = true
        else
          table.insert(newQueue, n)
        end
      end
      self.queue = newQueue

      -- Choose next number to call
      self.currentCalling = self.queue[1]
    end
  end
end

function Game:findAssignedBoothForCalledPlayer()
  if not self.calledForNumber then return nil end
  for i = 1, 4 do
    local b = self.booths[i]
    if b.assignedNumber == self.calledForNumber then
      return b
    end
  end
  return nil
end

function Game:updatePlayer(dt)
  if not self.canMove or self.mode == "intro" then return end

  local p = self.player
  local speed = PLAYER_SPEED

  -- Movement input: click-to-move is better for keyboard-only; implement simple WASD.
  local mx, my = 0, 0
  if lk.isDown("w") or lk.isDown("up") then my = my - 1 end
  if lk.isDown("s") or lk.isDown("down") then my = my + 1 end
  if lk.isDown("a") or lk.isDown("left") then mx = mx - 1 end
  if lk.isDown("d") or lk.isDown("right") then mx = mx + 1 end

  if mx ~= 0 or my ~= 0 then
    local mag = math.sqrt(mx * mx + my * my)
    mx, my = mx / mag, my / mag
    p.x = clamp(p.x + mx * speed * dt, roomLeft, roomRight)
    p.y = clamp(p.y + my * speed * dt, roomTop, roomBottom)
  end

  -- Collision with dispenser
  if self.mode == "ready" then
    if dist2(p.x, p.y, dispenserX, dispenserY) <= (dispenserRadius + PLAYER_RADIUS) ^ 2 then
      -- auto-take if player presses E
    end
  end

  -- Winning condition
  if self.mode == "called" then
    local b = self:findAssignedBoothForCalledPlayer()
    if b then
      if dist2(p.x, p.y, b.x, b.y) <= (boothRadius - 6) ^ 2 then
        self.mode = "won"
        self.canMove = false
        self.player.reachedBooth = b.id
        self.winTimer = 0
      end
    end
  end

  if self.mode == "won" then
    self.winTimer = self.winTimer + dt
    if self.winTimer >= 3.0 then
      -- For now: restart run (extend later for upgrades/prizes)
      self:resetForNewRun()
    end
  end
end

function Game:update(dt)
  self:updateQueueCalling(dt)
  self:updatePlayer(dt)
  self:updateNPCs(dt)
end


function Game:drawRoom()
  lg.setColor(0.12, 0.12, 0.15)
  lg.rectangle("fill", 0, 0, W, H)

  -- Outer room bounds
  lg.setColor(0.25, 0.25, 0.35)
  lg.rectangle("line", roomLeft, roomTop, roomRight - roomLeft, roomBottom - roomTop)

  -- Tables / decor placeholders
  lg.setColor(0.2, 0.2, 0.25)
  lg.rectangle("fill", 100, 180, 160, 70)

  -- Dispenser
  lg.setColor(0.65, 0.65, 0.75)
  lg.circle("fill", dispenserX, dispenserY, dispenserRadius)
  lg.setColor(0.1, 0.1, 0.15)
  lg.circle("fill", dispenserX, dispenserY, 12)
  lg.setColor(1, 1, 1)
  lg.printf("NUMBER", dispenserX - 44, dispenserY - 60, 88, "center")

  -- Call board
  lg.setColor(0.35, 0.35, 0.45)
  lg.rectangle("fill", callBoardX - 130, callBoardY - 40, 260, 90, 10, 10)
  lg.setColor(1, 1, 1)
  lg.printf("CALL", callBoardX - 110, callBoardY - 30, 220, "center")

  local callStr = "-"
  if self.calledForNumber then callStr = tostring(self.calledForNumber) end
  lg.setColor(1.0, 0.9, 0.3)
  lg.printf(callStr, callBoardX - 110, callBoardY + 5, 220, "center")

  -- Booths
  for i, b in ipairs(self.booths) do
    if b.busy then
      lg.setColor(0.75, 0.35, 0.35)
    else
      lg.setColor(0.35, 0.75, 0.45)
    end
    lg.circle("fill", b.x, b.y, boothRadius)
    lg.setColor(0.08, 0.08, 0.12)
    lg.circle("fill", b.x, b.y, 18)
    lg.setColor(1, 1, 1)
    lg.printf("BOOTH " .. b.id, b.x - 55, b.y - 14, 110, "center")
  end

  -- Player
  lg.setColor(0.2, 0.8, 1)
  lg.circle("fill", self.player.x, self.player.y, PLAYER_RADIUS)
  lg.setColor(0.05, 0.2, 0.25)
  lg.circle("fill", self.player.x + 3, self.player.y - 3, 5)

  -- UI hints
  lg.setColor(1, 1, 1)
  lg.print("WASD/Arrow keys: move", 20, H - 60)
  lg.print("E: take number (when near dispenser)", 20, H - 40)

  local help = nil
  if self.mode == "intro" then
    help = "Press Enter to start"
  elseif self.mode == "ready" then
    help = "Go to the dispenser and press E to take a number"
  elseif self.mode == "waiting" then
    help = "Waiting... be ready to go to your assigned booth when called"
  elseif self.mode == "called" then
    help = "Go to your booth!"
  elseif self.mode == "won" then
    help = "You win! Returning to lobby..."
  end

  if help then
    lg.setColor(1, 1, 1)
    lg.printf(help, 0, 10, W, "center")
  end
end

function Game:draw()
  self:drawRoom()

  -- extra status overlay
  lg.setColor(0, 0, 0, 0.3)
  lg.rectangle("fill", 20, 20, 320, 110, 10, 10)

  lg.setColor(1, 1, 1)
  local lines = {
    "Status: " .. self.mode,
    "Queue: " .. (#self.queue > 0 and table.concat(self.queue, ", ") or "empty"),
    "Next: " .. tostring(self.nextNumber),
    (self.calledForNumber and ("Your number: " .. tostring(self.calledForNumber)) or "Your number: -"),
    (self.mode == "called" and ("Assigned booth: " .. tostring(self:findAssignedBoothForCalledPlayer() and self:findAssignedBoothForCalledPlayer().id or "pending")) or "")
  }

  for i, s in ipairs(lines) do
    lg.print(s, 30, 30 + (i - 1) * 18)
  end

  if self.mode == "intro" then
    lg.setColor(1, 1, 1)
    lg.printf("WAITING ROOM SIMULATOR", 0, 160, W, "center")
    lg.printf("Press ENTER", 0, 210, W, "center")
  end
end

-- ---------- Love callbacks ----------
local game

function love.load()
  love.window.setMode(W, H, { resizable = false, vsync = 1 })
  font = love.graphics.newFont(14)
  lg.setFont(font)

  game = Game:new()
  game.mode = "intro"
end

function love.update(dt)
  if game.mode == "intro" then return end
  game:update(dt)
end

function love.draw()
  game:draw()
end

function love.keypressed(key)
  if game.mode == "intro" then
    if key == "return" or key == "kpenter" then
      game:resetForNewRun()
    end
    return
  end

  if key == "e" then
    local p = game.player
    if game.mode == "ready" then
      if dist2(p.x, p.y, dispenserX, dispenserY) <= (dispenserRadius + PLAYER_RADIUS) ^ 2 then
        game:takeNumber()
      end
    end
  end

  if key == "r" then
    game:resetForNewRun()
  end
end

function love.mousepressed(x, y, button)
  -- Future: click-to-move
end

