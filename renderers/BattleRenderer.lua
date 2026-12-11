-- OmniUI Modern Battle Interface Renderer
-- UI-Only cross-generation battle chrome overlay: floating battler HUDs, command deck, move matrix, and 2v2 targeting.

local Layout = require("mods.omni_ui.core.Layout")
local Widgets = require("mods.omni_ui.core.Widgets")
local MoveDatabase = require("mods.omni_ui.core.MoveDatabase")
local HookBoundary = require("mods.omni_ui.core.HookBoundary")
local AdapterResolver = require("mods.omni_ui.adapters.AdapterResolver")

local BattleRenderer = {}

local function isMaleGender(gender)
  local g = tostring(gender or ""):upper()
  return g == "M" or g == "MALE"
end

-- GBA healthboxes tick ~1 HP per frame. Follow the adapter target at that pace
-- so damage and heals slide instead of jumping when the live HP snaps.
BattleRenderer._hpTween = BattleRenderer._hpTween or {}

function BattleRenderer.tweenHp(id, target, maxHp, species)
  target = tonumber(target) or 0
  maxHp = math.max(1, tonumber(maxHp) or 1)
  species = tostring(species or "")
  local now = (love and love.timer and love.timer.getTime and love.timer.getTime()) or os.clock()
  local st = BattleRenderer._hpTween[id]
  if not st or st.species ~= species or st.maxHp ~= maxHp then
    BattleRenderer._hpTween[id] = { hp = target, maxHp = maxHp, species = species, t = now }
    return target
  end
  local dt = math.max(0, math.min(0.05, now - (st.t or now)))
  st.t = now
  local diff = target - st.hp
  if math.abs(diff) <= 0.05 then
    st.hp = target
    return st.hp
  end
  local step = 60 * dt
  if step >= math.abs(diff) then
    st.hp = target
  else
    st.hp = st.hp + ((diff > 0) and step or -step)
  end
  return st.hp
end

BattleRenderer._expTween = BattleRenderer._expTween or {}

function BattleRenderer.tweenExp(id, targetRatio, level, species)
  targetRatio = math.max(0, math.min(1, tonumber(targetRatio) or 0))
  level = tonumber(level) or 1
  species = tostring(species or "")
  local now = (love and love.timer and love.timer.getTime and love.timer.getTime()) or os.clock()
  local st = BattleRenderer._expTween[id]
  if not st or st.species ~= species or level < st.level then
    BattleRenderer._expTween[id] = { ratio = targetRatio, level = level, species = species, t = now }
    return targetRatio
  end
  local dt = math.max(0, math.min(0.05, now - (st.t or now)))
  st.t = now
  local step = 1.8 * dt
  if level > st.level then
    st.ratio = math.min(1, st.ratio + step)
    if st.ratio >= 0.995 and targetRatio < 0.995 then
      st.level = level
      st.ratio = 0
    end
    return st.ratio
  end
  if targetRatio >= st.ratio then
    st.ratio = math.min(targetRatio, st.ratio + step)
  else
    st.ratio = targetRatio
  end
  return st.ratio
end

function BattleRenderer.drawPartyBalls(x, y, balls, theme)
  balls = balls or {}
  for i = 1, 6 do
    local bStat = balls[i] or "empty"
    local bColor = theme.colors.surfaceHigh
    local bBorder = theme.colors.border
    if bStat == "ok" then
      bColor = theme.colors.hpGreen or theme.colors.accent
      bBorder = bColor
    elseif bStat == "status" then
      bColor = theme.colors.hpYellow or theme.colors.warn
      bBorder = bColor
    elseif bStat == "fainted" then
      bColor = theme.colors.hpRed or theme.colors.danger
      bBorder = bColor
    end
    love.graphics.setColor(bColor[1], bColor[2], bColor[3], 0.95)
    love.graphics.rectangle("fill", x + (i - 1) * 12, y, 8, 8, 2, 2)
    love.graphics.setColor(bBorder[1], bBorder[2], bBorder[3], 0.55)
    love.graphics.rectangle("line", x + (i - 1) * 12, y, 8, 8, 2, 2)
  end
end

local function wrappedLineCount(text, fontName, width)
  text = Layout.cleanText(tostring(text or ""))
  local font = Layout.getFont(fontName)
  if width > 0 and font and font.getWrap then
    local _, lines = font:getWrap(text, width)
    if type(lines) == "table" then return math.max(1, #lines) end
  end
  local tw = Layout.textWidth(text, fontName)
  return math.max(1, math.ceil(tw / math.max(1, width)))
end

local MOVE_CARD_GAP = 10
local MOVE_CARD_MAX_H = 104

local function moveGridFrame(deckY, deckH, gap)
  gap = gap or MOVE_CARD_GAP
  local rawH = math.floor((deckH - gap) / 2)
  local cardH = math.min(math.max(rawH, 0), MOVE_CARD_MAX_H)
  local gridH = cardH * 2 + gap
  local gridY = deckY + math.max(0, math.floor((deckH - gridH) / 2))
  return gridY, gridH, cardH
end

-- External modder hook registries
BattleRenderer.customActions = {}
BattleRenderer.customBadges = {}
BattleRenderer.moveDetailProviders = {}
BattleRenderer.moveCardProviders = {}
BattleRenderer.paused = false
BattleRenderer.lastLayout = nil

function BattleRenderer.setPaused(paused)
  BattleRenderer.paused = paused and true or false
end

function BattleRenderer.getLayout()
  return BattleRenderer.lastLayout
end

function BattleRenderer.registerAction(actionDef)
  if actionDef and actionDef.id then
    BattleRenderer.customActions[#BattleRenderer.customActions + 1] = actionDef
  end
end

function BattleRenderer.registerBadge(badgeDef)
  if badgeDef and badgeDef.render then
    BattleRenderer.customBadges[#BattleRenderer.customBadges + 1] = badgeDef
  end
end

function BattleRenderer.registerMoveDetailProvider(providerFn)
  if providerFn and type(providerFn) == "function" then
    BattleRenderer.moveDetailProviders[#BattleRenderer.moveDetailProviders + 1] = providerFn
  end
end

function BattleRenderer.registerMoveCardProvider(providerFn)
  if providerFn and type(providerFn) == "function" then
    BattleRenderer.moveCardProviders[#BattleRenderer.moveCardProviders + 1] = providerFn
    return true
  end
  return false
end

local function resolveMoveSlot(mv, slotIdx, battleInfo, game)
  if not mv or #BattleRenderer.moveCardProviders == 0 then return mv end
  local out = mv
  for _, prov in ipairs(BattleRenderer.moveCardProviders) do
    local ok, ov = pcall(prov, out, slotIdx, battleInfo, game)
    if ok and type(ov) == "table" then
      local merged = {}
      for k, v in pairs(out) do merged[k] = v end
      for k, v in pairs(ov) do merged[k] = v end
      out = merged
    end
  end
  return out
end

-- Gen 3 draws its own background, stage, and sprites. The HUD still overlays.
function BattleRenderer.usesThemedStage(game)
  local adapter = AdapterResolver.resolve(game)
  if adapter and adapter.generation == 3 then return false end
  return true
end

-- The GBA battle textbox is the bottom 48 rows of the 160-tall screen. The
-- terrain art under it is empty, so the console has to cover that rectangle
-- or the intro and the command menu leave a black bar. Gen 1/2 keep the
-- floating deck over the themed stage.
function BattleRenderer.consoleBand(game, viewport, vw, vh)
  if BattleRenderer.usesThemedStage(game) then return nil end
  local frame = Layout.sceneFrame(vw, vh, viewport)
  local y = frame.y + math.floor(frame.h * 112 / 160)
  return {
    x = frame.x,
    y = y,
    w = frame.w,
    h = math.max(1, (frame.y + frame.h) - y),
  }
end

-- A battle-frame message belongs in the console, not the field dialogue box.
function BattleRenderer.battleMessageText()
  local ok, Message = pcall(require, "src.ui.game3.message")
  if not ok or type(Message) ~= "table" then return nil, false end
  if not (Message.isOpen and Message.isOpen()) then return nil, false end
  if not (Message.frameKind and Message.frameKind() == "battle") then return nil, false end
  local raw = (Message.currentPage and Message.currentPage()) or ""
  local waiting = Message.isWaiting and Message.isWaiting() or false
  raw = tostring(raw)
  local revealed = tonumber(Message._revealed)
  if not waiting and revealed and revealed >= 0 and revealed < #raw then
    raw = raw:sub(1, revealed)
  end
  return Layout.cleanText(raw), waiting
end

-- Composites Themed Arena Field & Battle Scene on render.compose
function BattleRenderer.composeBattleScene(renderer, ctx, theme, game)
  if not ctx or not ctx.uiCanvas then return false end
  local ww, wh = ctx.ww, ctx.wh
  local ox, oy = ctx.ox, ctx.oy
  local sx, sy = ctx.Sx, ctx.Sy
  local dpiX, dpiY = ctx.dpiX or 1, ctx.dpiY or 1

  local initDepth = love and love.graphics and love.graphics.getStackDepth and love.graphics.getStackDepth() or 0
  love.graphics.push("all")

  -- 1. Dark Themed Arena Surround Background
  love.graphics.setColor(theme.bg[1], theme.bg[2], theme.bg[3], 1.0)
  love.graphics.rectangle("fill", 0, 0, ww, wh)

  -- Theme atmospheric background layer (holographic grids, scanlines, particle fields)
  if theme.drawBackground and type(theme.drawBackground) == "function" then
    pcall(theme.drawBackground, theme, ww, wh, "battle", 1.0)
  end

  -- 2. Modern 3D Battle Pedestals / Stages (only shown once Pokémon are active on the field, not during trainer intros)
  local adapter = AdapterResolver.resolve(game or (renderer and renderer.game))
  local battleInfo = adapter and adapter:updateBattleInfo()

  local drawFoePlatform = not battleInfo or (battleInfo.showEnemyTrainer ~= true and battleInfo.enemyMonOut ~= false)
  local drawPlayerPlatform = not battleInfo or (battleInfo.showPlayerBack ~= true and battleInfo.playerMonOut ~= false)

  local surfColor = theme.colors.surface or { 0.19, 0.20, 0.27 }
  local rimColor = theme.colors.raised or theme.colors.surfaceHigh or { 0.25, 0.27, 0.35 }
  local crustColor = theme.colors.crust or theme.colors.surfaceHigh or theme.bg or { 0.11, 0.11, 0.16 }
  local edgeColor = theme.colors.border or { 0.35, 0.40, 0.50 }

  -- Unified 3D isometric perspective viewing tilt ratio (shared across both stages)
  local platformTilt = 0.31

  -- Opponent Stage (Upper Right, under foe sprite)
  if drawFoePlatform and love.graphics.ellipse then
    local foePlatX = ox + math.floor(124 * sx)
    local foePlatY = oy + math.floor(58 * sy)
    local foeRx = math.floor(38 * sx)
    local foeRy = math.floor(foeRx * platformTilt)
    local foeDepth = math.max(3, math.floor(5 * sy))

    -- Ground shadow
    love.graphics.setColor(0, 0, 0, 0.35)
    love.graphics.ellipse("fill", foePlatX, foePlatY + foeDepth + 3 * sy, foeRx + 3 * sx, foeRy + 2 * sy)

    -- Cylinder body (3D rim)
    love.graphics.setColor(crustColor[1], crustColor[2], crustColor[3], 0.95)
    love.graphics.ellipse("fill", foePlatX, foePlatY + foeDepth, foeRx, foeRy)
    love.graphics.rectangle("fill", foePlatX - foeRx, foePlatY, foeRx * 2, foeDepth)

    -- Top platform disk & inner highlight
    love.graphics.setColor(surfColor[1], surfColor[2], surfColor[3], 0.95)
    love.graphics.ellipse("fill", foePlatX, foePlatY, foeRx, foeRy)
    love.graphics.setColor(rimColor[1], rimColor[2], rimColor[3], 0.65)
    love.graphics.ellipse("fill", foePlatX, foePlatY, foeRx * 0.75, foeRy * 0.75)
    love.graphics.setColor(edgeColor[1], edgeColor[2], edgeColor[3], 0.60)
    love.graphics.setLineWidth(1.5)
    love.graphics.ellipse("line", foePlatX, foePlatY, foeRx, foeRy)
  end

  -- Player Stage (Foreground Lower Left, positioned under player Pokémon's feet/baseline)
  if drawPlayerPlatform and love.graphics.ellipse then
    local playerPlatX = ox + math.floor(40 * sx)
    local playerPlatY = oy + math.floor(110 * sy)
    local playerRx = math.floor(52 * sx)
    local playerRy = math.floor(playerRx * platformTilt)
    local playerDepth = math.max(3, math.floor(5 * sy))

    -- Ground shadow
    love.graphics.setColor(0, 0, 0, 0.35)
    love.graphics.ellipse("fill", playerPlatX, playerPlatY + playerDepth + 3 * sy, playerRx + 3 * sx, playerRy + 2 * sy)

    -- Cylinder body (3D rim)
    love.graphics.setColor(crustColor[1], crustColor[2], crustColor[3], 0.95)
    love.graphics.ellipse("fill", playerPlatX, playerPlatY + playerDepth, playerRx, playerRy)
    love.graphics.rectangle("fill", playerPlatX - playerRx, playerPlatY, playerRx * 2, playerDepth)

    -- Top platform disk & inner highlight
    love.graphics.setColor(surfColor[1], surfColor[2], surfColor[3], 0.95)
    love.graphics.ellipse("fill", playerPlatX, playerPlatY, playerRx, playerRy)
    love.graphics.setColor(rimColor[1], rimColor[2], rimColor[3], 0.65)
    love.graphics.ellipse("fill", playerPlatX, playerPlatY, playerRx * 0.75, playerRy * 0.75)
    love.graphics.setColor(edgeColor[1], edgeColor[2], edgeColor[3], 0.60)
    love.graphics.setLineWidth(1.5)
    love.graphics.ellipse("line", playerPlatX, playerPlatY, playerRx, playerRy)
  end

  -- 3. Blit Pokémon battle scene with solid authentic pixels (no transparent holes in sprite highlights)
  love.graphics.setColor(1, 1, 1, 1)
  if ctx.generation == 2 or ctx.sceneCanvas or not renderer.blitCanvas then
    love.graphics.draw(ctx.uiCanvas, 0, 0)
  elseif renderer.blitCanvas then
    renderer:blitCanvas(ctx.uiCanvas, sx, sy, ctx.zones, sx, sy, ox, oy,
                        ctx.viewX or 0, ctx.viewY or 0, ctx.viewWidth or ww, ctx.viewHeight or wh, dpiX, dpiY)
  else
    love.graphics.draw(ctx.uiCanvas, ox, oy, 0, sx, sy)
  end

  love.graphics.pop()
  if love and love.graphics and love.graphics.getStackDepth then
    while love.graphics.getStackDepth() > initDepth do
      love.graphics.pop()
    end
  end
  return true
end

-- Renders Opponent Battler HUD Card (Single or Double)
function BattleRenderer.drawOpponentHud(game, enemy, x, y, w, h, theme, opts)
  if not enemy or not enemy.active then return end
  h = h or 62
  local compact = (opts and opts.compact) or (h <= 42)

  -- 1. Main Floating HUD Card
  Layout.drawCard(x, y, w, h, {
    color = theme.colors.surface,
    borderColor = theme.colors.border,
    borderWidth = 1,
    radius = compact and 8 or (theme.metrics and theme.metrics.radius.card or 12),
  })

  local maxHp = math.max(1, enemy.maxHp or 1)
  local tweenId = tostring(enemy.hudKey or "enemy") .. ":" .. tostring(enemy.species or enemy.name or "")
  local curHp = BattleRenderer.tweenHp(tweenId, enemy.shownHp or enemy.hp or 0, maxHp, enemy.species or enemy.name)

  if compact then
    local nameStr = tostring(enemy.name or enemy.species or "FOE"):upper()
    local levelStr = ("Lv.%d"):format(enemy.level or 1)
    local rightX = x + w - 10
    local enemyStatus = enemy.status
    if enemyStatus and enemyStatus ~= 0 and enemyStatus ~= "" and enemyStatus ~= "0" then
      local statLabel = tostring(enemyStatus):upper()
      local bw = Layout.textWidth(statLabel, "tiny") + 10
      Layout.drawBadge(rightX - bw, y + 4, statLabel, { kind = "danger", font = "tiny", height = 13, width = bw })
      rightX = rightX - bw - 4
    end

    local lw = Layout.textWidth(levelStr, "tiny")
    local hasGender = enemy.gender ~= nil
    local gw = hasGender and (Layout.textWidth("♂", "tiny") + 3) or 0
    local maxNameW = math.max(36, rightX - (x + 10) - lw - gw - 6)
    local nw = math.min(Layout.textWidth(nameStr, "caption"), maxNameW)
    Layout.drawText(nameStr, x + 10, y + 4, { font = "caption", color = theme.colors.heading, bold = true, width = maxNameW })
    Layout.drawText(levelStr, x + 13 + nw, y + 5, { font = "tiny", color = theme.colors.textDim, bold = true })
    if hasGender then
      local male = isMaleGender(enemy.gender)
      local gColor = male and (theme.colors.sapphire or theme.colors.expBlue) or (theme.colors.pink or theme.colors.hpRed)
      Layout.drawText(male and "♂" or "♀", x + 16 + nw + lw, y + 5, { font = "tiny", color = gColor, bold = true })
    end

    local pctStr = ("%d%%"):format(math.floor(math.max(0, math.min(1, curHp / maxHp)) * 100))
    local pctW = Layout.textWidth(pctStr, "tiny")
    local barW = math.max(24, w - 20 - pctW - 6)
    Layout.drawHealthBar(x + 10, y + h - 10, barW, 5, curHp, maxHp, { radius = 2 })
    Layout.drawText(pctStr, x + w - 10 - pctW, y + h - 13, { font = "tiny", color = theme.colors.textDim, bold = true })
  else
    -- 2. Battler Header: Name + Level + Gender + Caught Icon + Status
    local nameStr = tostring(enemy.name or enemy.species or "FOE"):upper()
    local levelStr = ("Lv.%d"):format(enemy.level or 1)
    Layout.drawText(nameStr, x + 14, y + 8, { font = "headline", color = theme.colors.heading, bold = true })
    local nw = Layout.textWidth(nameStr, "headline")

    Layout.drawText(levelStr, x + 18 + nw, y + 10, { font = "tiny", color = theme.colors.textDim, bold = true })
    local lw = Layout.textWidth(levelStr, "tiny")

    if enemy.gender then
      local male = isMaleGender(enemy.gender)
      local gColor = male and (theme.colors.sapphire or theme.colors.expBlue) or (theme.colors.pink or theme.colors.hpRed)
      local gSym = male and "♂" or "♀"
      Layout.drawText(gSym, x + 22 + nw + lw, y + 9, { font = "tiny", color = gColor, bold = true })
    end

    -- Caught ball icon / status badge on top right
    local rightX = x + w - 14
    local enemyStatus = enemy.status
    if enemyStatus and enemyStatus ~= 0 and enemyStatus ~= "" and enemyStatus ~= "0" then
      local statLabel = tostring(enemyStatus):upper()
      local bw = Layout.textWidth(statLabel, "tiny") + 16
      Layout.drawBadge(rightX - bw, y + 7, statLabel, { kind = "danger", font = "tiny", height = 18, width = bw })
      rightX = rightX - bw - 6
    end

    if enemy.isCaught then
      local bw = Layout.textWidth("CAUGHT", "tiny") + 16
      Layout.drawBadge(rightX - bw, y + 7, "CAUGHT", { kind = "team", font = "tiny", height = 18, width = bw })
      rightX = rightX - bw - 6
    end

    -- 3. Health Bar Meter. hudKey keeps same-species doubles from sharing a tween.
    local barY = y + 30
    local barW = w - 28
    Layout.drawHealthBar(x + 14, barY, barW, 7, curHp, maxHp, {
      radius = 3,
    })

    -- 4. HP Percentage + foe party balls (how many Pokémon they still have)
    local pctStr = ("%d%%"):format(math.floor(math.max(0, math.min(1, curHp / maxHp)) * 100))
    Layout.drawText(pctStr, x + 14, barY + 11, { font = "tiny", color = theme.colors.textDim, bold = true })
    BattleRenderer.drawPartyBalls(x + w - 14 - 68, barY + 13, enemy.partyBalls, theme)
  end

  -- 5. Sandboxed Modder Custom Badges
  for idx, badgeDef in ipairs(BattleRenderer.customBadges) do
    if badgeDef.side == "enemy" or badgeDef.side == "both" or not badgeDef.side then
      HookBoundary.safeRender("badge_enemy_" .. idx, badgeDef.render, enemy, x, y, theme, w, h, enemy.raw or enemy)
    end
  end
end

-- Renders Player Battler HUD Card
function BattleRenderer.drawPlayerHud(game, player, x, y, w, h, theme, opts)
  if not player or not player.active then return end
  h = h or 78
  local compact = (opts and opts.compact) or (h <= 46)

  -- 1. Main Floating HUD Card. Commanding outline marks which ally is picking a move.
  local borderColor = theme.colors.border
  local borderWidth = 1
  if player.commanding then
    borderColor = theme.colors.borderStrong or theme.colors.accent or theme.colors.border
    borderWidth = 2
  end
  Layout.drawCard(x, y, w, h, {
    color = theme.colors.surface,
    borderColor = borderColor,
    borderWidth = borderWidth,
    radius = compact and 8 or (theme.metrics and theme.metrics.radius.card or 12),
  })

  local maxHp = math.max(1, player.maxHp or 1)
  local tweenId = tostring(player.hudKey or "player") .. ":" .. tostring(player.species or player.name or "")
  local curHp = BattleRenderer.tweenHp(tweenId, player.shownHp or player.hp or 0, maxHp, player.species or player.name)

  if compact then
    local nameStr = tostring(player.name or player.species or "POKÉMON"):upper()
    local levelStr = ("Lv.%d"):format(player.level or 1)
    local rightX = x + w - 10
    local playerStatus = player.status
    if playerStatus and playerStatus ~= 0 and playerStatus ~= "" and playerStatus ~= "0" then
      local statLabel = tostring(playerStatus):upper()
      local bw = Layout.textWidth(statLabel, "tiny") + 10
      Layout.drawBadge(rightX - bw, y + 3, statLabel, { kind = "danger", font = "tiny", height = 13, width = bw })
      rightX = rightX - bw - 4
    end

    local lw = Layout.textWidth(levelStr, "tiny")
    local hasGender = player.gender ~= nil
    local gw = hasGender and (Layout.textWidth("♂", "tiny") + 3) or 0
    local maxNameW = math.max(36, rightX - (x + 10) - lw - gw - 6)
    local nw = math.min(Layout.textWidth(nameStr, "caption"), maxNameW)
    Layout.drawText(nameStr, x + 10, y + 3, { font = "caption", color = theme.colors.heading, bold = true, width = maxNameW })
    Layout.drawText(levelStr, x + 13 + nw, y + 4, { font = "tiny", color = theme.colors.textDim, bold = true })
    if hasGender then
      local male = isMaleGender(player.gender)
      local gColor = male and (theme.colors.sapphire or theme.colors.expBlue) or (theme.colors.pink or theme.colors.hpRed)
      Layout.drawText(male and "♂" or "♀", x + 16 + nw + lw, y + 4, { font = "tiny", color = gColor, bold = true })
    end

    Layout.drawHealthBar(x + 10, y + 18, w - 20, 5, curHp, maxHp, { radius = 2 })
    local hpStr = ("%d / %d"):format(curHp, maxHp)
    local hpW = Layout.textWidth(hpStr, "tiny")
    Layout.drawText(hpStr, x + w - 10 - hpW, y + 24, { font = "tiny", color = theme.colors.heading, bold = true })
  elseif h <= 62 then
    -- Condensed portrait HUD: party balls sit right of HP numbers, EXP bar hugs the bottom edge.
    local nameStr = tostring(player.name or player.species or "POKÉMON"):upper()
    local levelStr = ("Lv.%d"):format(player.level or 1)
    local rightX = x + w - 12
    local playerStatus = player.status
    if playerStatus and playerStatus ~= 0 and playerStatus ~= "" and playerStatus ~= "0" then
      local statLabel = tostring(playerStatus):upper()
      local bw = Layout.textWidth(statLabel, "tiny") + 10
      Layout.drawBadge(rightX - bw, y + 5, statLabel, { kind = "danger", font = "tiny", height = 14, width = bw })
      rightX = rightX - bw - 4
    end

    local held = player.heldItem
    if held and held ~= 0 and held ~= "" and held ~= "0" then
      local itemLabel = tostring(held):gsub("_", " "):upper()
      local bw = math.min(56, Layout.textWidth(itemLabel, "tiny") + 10)
      if rightX - bw > x + 90 then
        Layout.drawBadge(rightX - bw, y + 5, itemLabel, { kind = "bag", font = "tiny", height = 14, width = bw })
        rightX = rightX - bw - 4
      end
    end

    local lw = Layout.textWidth(levelStr, "tiny")
    local hasGender = player.gender ~= nil
    local gw = hasGender and (Layout.textWidth("♂", "tiny") + 3) or 0
    local nameFont = (w < 170) and "caption" or "button"
    local maxNameW = math.max(40, rightX - (x + 12) - lw - gw - 8)
    if Layout.textWidth(nameStr, nameFont) > maxNameW and nameFont == "button" then
      nameFont = "caption"
    end
    local nw = math.min(Layout.textWidth(nameStr, nameFont), maxNameW)
    Layout.drawText(nameStr, x + 12, y + 5, { font = nameFont, color = theme.colors.heading, bold = true, width = maxNameW })
    Layout.drawText(levelStr, x + 15 + nw, y + 6, { font = "tiny", color = theme.colors.textDim, bold = true })
    if hasGender then
      local male = isMaleGender(player.gender)
      local gColor = male and (theme.colors.sapphire or theme.colors.expBlue) or (theme.colors.pink or theme.colors.hpRed)
      Layout.drawText(male and "♂" or "♀", x + 18 + nw + lw, y + 6, { font = "tiny", color = gColor, bold = true })
    end

    Layout.drawHealthBar(x + 12, y + 23, w - 24, 6, curHp, maxHp, { radius = 3 })

    local hpStr = ("HP %d/%d"):format(curHp, maxHp)
    Layout.drawText(hpStr, x + 12, y + 32, { font = "tiny", color = theme.colors.heading, bold = true })
    BattleRenderer.drawPartyBalls(x + w - 12 - 68, y + 34, player.partyBalls, theme)

    local expRatio = player.expAnimated and (player.expRatio or 0)
      or BattleRenderer.tweenExp(tweenId, player.expRatio or 0, player.level or 1, player.species or player.name)
    Layout.drawProgressBar(x + 12, y + h - 7, w - 24, 3, expRatio * 1000, 1000, {
      color = theme.colors.sapphire or theme.colors.expBlue or theme.colors.accent,
      radius = 2,
    })
  else
    -- 2. Battler Header: Name + Level + Gender + Held Item
    local nameStr = tostring(player.name or player.species or "POKÉMON"):upper()
    local levelStr = ("Lv.%d"):format(player.level or 1)
    Layout.drawText(nameStr, x + 14, y + 8, { font = "headline", color = theme.colors.heading, bold = true })
    local nw = Layout.textWidth(nameStr, "headline")

    Layout.drawText(levelStr, x + 18 + nw, y + 10, { font = "tiny", color = theme.colors.textDim, bold = true })
    local lw = Layout.textWidth(levelStr, "tiny")

    if player.gender then
      local male = isMaleGender(player.gender)
      local gColor = male and (theme.colors.sapphire or theme.colors.expBlue) or (theme.colors.pink or theme.colors.hpRed)
      local gSym = male and "♂" or "♀"
      Layout.drawText(gSym, x + 22 + nw + lw, y + 9, { font = "tiny", color = gColor, bold = true })
    end

    -- Status & Held item badges on top right (anchored from right edge inward)
    local rightX = x + w - 14
    local playerStatus = player.status
    if playerStatus and playerStatus ~= 0 and playerStatus ~= "" and playerStatus ~= "0" then
      local statLabel = tostring(playerStatus):upper()
      local bw = Layout.textWidth(statLabel, "tiny") + 16
      Layout.drawBadge(rightX - bw, y + 7, statLabel, { kind = "danger", font = "tiny", height = 18, width = bw })
      rightX = rightX - bw - 6
    end

    local held = player.heldItem
    if held and held ~= 0 and held ~= "" and held ~= "0" then
      local itemLabel = tostring(held):gsub("_", " "):upper()
      local bw = Layout.textWidth(itemLabel, "tiny") + 16
      local maxItemW = math.max(32, rightX - (x + 28 + nw + lw))
      if bw > maxItemW then
        bw = maxItemW
      end
      Layout.drawBadge(rightX - bw, y + 7, itemLabel, { kind = "bag", font = "tiny", height = 18, width = bw })
      rightX = rightX - bw - 6
    end

    -- 3. Health Bar Meter. hudKey keeps same-species doubles from sharing a tween.
    local compactHud = (h <= 72)
    local barY = y + (compactHud and 25 or 28)
    local barW = w - 28
    Layout.drawHealthBar(x + 14, barY, barW, 7, curHp, maxHp, {
      radius = 3,
    })

    -- 4. HP Numbers ("HP 78 / 78")
    local hpStr = ("HP  %d / %d"):format(curHp, maxHp)
    Layout.drawText(hpStr, x + 14, barY + (compactHud and 9 or 11), { font = "tiny", color = theme.colors.heading, bold = true })

    -- EXP Progress Bar
    local expY = barY + (compactHud and 22 or 25)
    local expRatio = player.expAnimated and (player.expRatio or 0)
      or BattleRenderer.tweenExp(tweenId, player.expRatio or 0, player.level or 1, player.species or player.name)
    Layout.drawProgressBar(x + 14, expY, barW, 3, expRatio * 1000, 1000, {
      color = theme.colors.sapphire or theme.colors.expBlue or theme.colors.accent,
      radius = 2,
    })

    -- 5. Party Ball indicators
    BattleRenderer.drawPartyBalls(x + 14, y + h - (compactHud and 12 or 14), player.partyBalls, theme)
  end

  -- 6. Sandboxed Modder Custom Badges
  for idx, badgeDef in ipairs(BattleRenderer.customBadges) do
    if badgeDef.side == "player" or badgeDef.side == "both" or not badgeDef.side then
      HookBoundary.safeRender("badge_player_" .. idx, badgeDef.render, player, x, y, theme, w, h, player.raw or player)
    end
  end
end

-- Renders Matrix 1: Action Command Deck (D-Pad Navigable 2x2 Menu)
function BattleRenderer.drawActionDeck(deckX, deckY, deckW, deckH, battleInfo, theme, opts)
  local baseActions = battleInfo.actions or {
    { id = "FIGHT", label = "FIGHT" },
    { id = "POKEMON", label = "POKÉMON" },
    { id = "BAG", label = "BAG" },
    { id = "RUN", label = "RUN" },
  }
  local actions = baseActions
  if #BattleRenderer.customActions > 0 then
    actions = {}
    local seen = {}
    for _, a in ipairs(baseActions) do
      actions[#actions + 1] = a
      if a.id then seen[a.id] = true end
    end
    for _, ca in ipairs(BattleRenderer.customActions) do
      if not seen[ca.id] then
        local show = true
        if type(ca.show) == "function" then
          local ok, res = pcall(ca.show, battleInfo, opts and opts.game)
          show = ok and (res and true or false)
        end
        if show then
          actions[#actions + 1] = ca
          seen[ca.id] = true
        end
      end
    end
  end

  local selIdx = battleInfo.selectedAction or 1
  local btnW = math.floor((deckW - 10) / 2)
  local btnH = math.floor((deckH - 10) / 2)

  for i, act in ipairs(actions) do
    if i <= 4 then
      local col = (i - 1) % 2
      local row = math.floor((i - 1) / 2)
      local bx = deckX + col * (btnW + 10)
      local by = deckY + row * (btnH + 10)
      local isSel = (i == selIdx)

      local labelText = isSel and ("▶ " .. act.label) or ("  " .. act.label)
      local tile = opts and opts.tileColor

      if isSel then
        -- Focused Action Button: Mauve fill with Crust bold text
        Layout.drawButton(bx, by, btnW, btnH, labelText, {
          kind = "primary",
          selected = true,
          font = "button",
          align = "center",
        })
      else
        -- Unfocused Action Button: Clean Surface0 tile
        Layout.drawButton(bx, by, btnW, btnH, labelText, {
          kind = "ghost",
          selected = false,
          font = "button",
          align = "center",
          color = tile,
        })
      end
    end
  end
end

-- Renders Matrix 2: Move Selection Matrix (D-Pad Navigable 2x2 Move Grid with PP)
function BattleRenderer.drawMoveMatrix(deckX, deckY, deckW, deckH, battleInfo, theme, game)
  local moves = battleInfo.moves or {}
  local selIdx = battleInfo.selectedMove or 1
  local gap = (deckH < 90) and 6 or MOVE_CARD_GAP
  local cardW = math.floor((deckW - gap) / 2)
  local gridY, _, cardH = moveGridFrame(deckY, deckH, gap)
  local tall = cardH >= 78
  local moveRects = BattleRenderer.lastLayout and BattleRenderer.lastLayout.moveRects

  for i = 1, 4 do
    local mv = resolveMoveSlot(moves[i], i, battleInfo, game)
    local col = (i - 1) % 2
    local row = math.floor((i - 1) / 2)
    local cx = deckX + col * (cardW + gap)
    local cy = gridY + row * (cardH + gap)
    if moveRects then
      moveRects[i] = { x = cx, y = cy, w = cardW, h = cardH }
    end
    local isSel = (i == selIdx)

    local cardColor = isSel and theme.colors.raised or theme.colors.surface
    local borderColor = isSel and (theme.colors.borderStrong or theme.colors.accent) or theme.colors.border

    Layout.drawCard(cx, cy, cardW, cardH, {
      color = cardColor,
      borderColor = borderColor,
      borderWidth = isSel and 2 or 1,
      radius = theme.metrics and theme.metrics.radius.card or 8,
    })

    if mv and mv.id and mv.id ~= "" then
      local tName = tostring(mv.type or "NORMAL"):upper()
      local nameColor = isSel and theme.colors.heading or theme.colors.text
      local prefix = isSel and "▶ " or ""
      local fullName = prefix .. tostring(mv.name or mv.id):upper()

      if cardH < 38 then
        local ppStr = ("%d/%d"):format(mv.pp or 0, mv.maxPP or 0)
        local ppColor = (mv.pp and mv.pp <= 0) and theme.colors.hpRed or theme.colors.text
        local ppW = Layout.textWidth(ppStr, "tiny")
        local badgeH = math.max(10, math.min(14, cardH - 6))
        local badgeW = Layout.textWidth(tName, "tiny") + 8
        local rightEdge = cx + cardW - 8
        if cardW >= 120 and (cardW - 16 - ppW - badgeW - 6) >= 48 then
          Widgets.drawTypeBadge(tName, rightEdge - badgeW, cy + math.floor((cardH - badgeH) / 2), {
            width = badgeW,
            height = badgeH,
            font = "tiny",
          })
          rightEdge = rightEdge - badgeW - 5
        end
        local ppX = rightEdge - ppW
        local ppY = cy + math.max(2, math.floor((cardH - Layout.textHeight("tiny")) / 2))
        Layout.drawText(ppStr, ppX, ppY, { font = "tiny", color = ppColor, bold = true })

        local maxNameW = math.max(32, ppX - (cx + 8) - 6)
        local moveFont = (cardH >= 30 and Layout.textWidth(fullName, "caption") <= maxNameW) and "caption" or "tiny"
        local rowY = cy + math.max(2, math.floor((cardH - Layout.textHeight(moveFont)) / 2))
        Layout.drawText(fullName, cx + 8, rowY, {
          font = moveFont,
          color = nameColor,
          bold = true,
          width = maxNameW,
        })
      else
        local maxNameW = cardW - 20
        local compactCard = cardH < 52
        local moveFont = tall and "headline" or (compactCard and "caption" or "button")
        if Layout.textWidth(fullName, moveFont) > maxNameW then
          moveFont = compactCard and "tiny" or "button"
          if Layout.textWidth(fullName, moveFont) > maxNameW then
            moveFont = compactCard and "tiny" or "caption"
          end
        end
        local padV = compactCard and 4 or 8
        local nameY = cy + padV
        Layout.drawText(fullName, cx + 10, nameY, {
          font = moveFont,
          color = nameColor,
          bold = true,
          width = maxNameW,
        })

        local ppStr = ("PP %d/%d"):format(mv.pp or 0, mv.maxPP or 0)
        local ppColor = (mv.pp and mv.pp <= 0) and theme.colors.hpRed or theme.colors.text
        local pwrStr = MoveDatabase.getPowerString(mv)
        local statFont = tall and "caption" or "tiny"
        local badgeFont = tall and "caption" or "tiny"
        local badgeH = tall and 18 or (compactCard and 14 or 16)
        local badgeW = Layout.textWidth(tName, badgeFont) + (compactCard and 10 or 14)
        local ppH = Layout.textHeight(statFont)
        local ppY = cy + cardH - ppH - padV
        local metaY = nameY + Layout.textHeight(moveFont) + 6

        if metaY + badgeH + 4 < ppY then
          Widgets.drawTypeBadge(tName, cx + 10, metaY, {
            width = badgeW,
            height = badgeH,
            font = badgeFont,
          })
          Layout.drawText("PWR " .. pwrStr, cx + 18 + badgeW, metaY + 1, {
            font = statFont,
            color = theme.colors.textDim,
            bold = true,
          })
        elseif 10 + Layout.textWidth(ppStr, statFont) + 6 + badgeW <= cardW - 6 then
          Widgets.drawTypeBadge(tName, cx + cardW - badgeW - 6, ppY, {
            width = badgeW,
            height = badgeH,
            font = badgeFont,
          })
        end

        Layout.drawText(ppStr, cx + 10, ppY, { font = statFont, color = ppColor, bold = true })
      end
    else
      Layout.drawText("--", cx + math.floor(cardW / 2) - 8, cy + math.floor(cardH / 2) - 8, {
        font = tall and "headline" or "body",
        color = theme.colors.textMuted,
      })
    end
  end
end

-- Renders Matrix 3: Double Battle Target Selection Matrix
function BattleRenderer.drawTargetMatrix(deckX, deckY, deckW, deckH, battleInfo, theme)
  local targets = battleInfo.validTargets or {
    { index = 1, label = "FOE 1", valid = true, isSpread = false },
    { index = 2, label = "FOE 2", valid = true, isSpread = false },
    { index = 3, label = "ALLY", valid = true, isSpread = false },
    { index = 4, label = "SELF", valid = false, isSpread = false },
  }

  local selIdx = battleInfo.selectedTarget or 1
  local cardW = math.floor((deckW - 10) / 2)
  local cardH = math.floor((deckH - 10) / 2)

  for i, tgt in ipairs(targets) do
    if i <= 4 then
      local col = (i - 1) % 2
      local row = math.floor((i - 1) / 2)
      local cx = deckX + col * (cardW + 10)
      local cy = deckY + row * (cardH + 10)
      local isSel = (i == selIdx)

      local labelText = isSel and ("▶ " .. tgt.label) or tgt.label
      local btnKind = tgt.valid and (isSel and "primary" or "ghost") or "danger"
      Layout.drawButton(cx, cy, cardW, cardH, labelText, {
        kind = btnKind,
        selected = isSel,
        font = "button",
      })

      if tgt.isSpread then
        Layout.drawBadge(cx + cardW - 54, cy + 4, "SPREAD", { kind = "warn", font = "tiny", height = 18 })
      end
    end
  end
end

-- Place a doubles HUD pair inside the single-card footprint on opposite sides
-- (foe pair stacked top-left, player pair stacked bottom-right) so none of the
-- 4 Pokémon in play are covered. Singles return the original anchors unchanged.
local DOUBLE_STACK_GAP = 4
local DOUBLE_OPP_H = 32
local DOUBLE_PLAYER_H = 38

function BattleRenderer.layoutDoubleHuds(anchors, flags)
  anchors = anchors or {}
  flags = flags or {}
  local hudW = anchors.hudW or 200
  local hudH = anchors.hudH or 62
  local playerHudH = anchors.playerHudH or 76
  local oppX = anchors.oppX or 0
  local oppY = anchors.oppY or 0
  local playerHudX = anchors.playerHudX or 0
  local playerHudY = anchors.playerHudY or 0
  local deckY = anchors.deckY or (playerHudY + playerHudH + 8)
  local left = anchors.left or math.min(oppX, playerHudX)
  local right = anchors.right or math.max(oppX + hudW, playerHudX + hudW)
  local baseHudW = hudW
  local showPlayer2 = flags.showPlayer2 and true or false
  local showEnemy2 = flags.showEnemy2 and true or false

  local out = {
    hudW = hudW,
    hudH = hudH,
    playerHudH = playerHudH,
    oppX = oppX,
    oppY = oppY,
    playerHudX = playerHudX,
    playerHudY = playerHudY,
    deckY = deckY,
    left = left,
    right = right,
    compactDouble = false,
  }
  if not showPlayer2 and not showEnemy2 then
    return out
  end

  local available = math.max(0, right - left)
  out.compactDouble = true
  hudW = math.max(120, math.min(baseHudW, 190, available))
  out.hudW = hudW

  if showEnemy2 then
    out.hudH = math.min(hudH, DOUBLE_OPP_H)
    out.oppX = math.max(left, math.min(oppX, right - hudW))
    out.oppY = oppY
    out.opp2X = out.oppX
    out.opp2Y = out.oppY + out.hudH + DOUBLE_STACK_GAP
  end

  if showPlayer2 then
    out.playerHudH = math.min(playerHudH, DOUBLE_PLAYER_H)
    out.playerHudX = math.max(left, right - hudW)
    out.playerHudY = deckY - out.playerHudH - 6
    out.player2X = out.playerHudX
    out.player2Y = out.playerHudY - out.playerHudH - DOUBLE_STACK_GAP
  end

  out.playerHudX = math.max(left, math.min(out.playerHudX, right - hudW))
  out.oppX = math.max(left, math.min(out.oppX, right - hudW))
  if out.player2X then
    out.player2X = math.max(left, math.min(out.player2X, right - hudW))
  end
  if out.opp2X then
    out.opp2X = math.max(left, math.min(out.opp2X, right - hudW))
  end
  return out
end

-- Phone battle chrome tracks the cart. HUDs sit on the picture. The command
-- deck may drop into the letterbox under it so move text has a real card.
-- Desktop never calls this.
function BattleRenderer.handheldGeometry(game, ctx, viewport, vw, vh, nativeBand)
  local frame = Layout.sceneFrame(vw, vh, viewport)
  local touch = Layout.touchReserve()
  local safeTop = math.max(ctx.safeInsetTop or 0, touch.top or 0)
  local bottomLimit = vh - math.max(8, touch.bottom or 0)
  local maxBottom = (frame.cut and frame.viewY and frame.viewH) and (frame.viewY + frame.viewH) or bottomLimit
  local hudH = ctx.isUltraCompact and 52 or 62
  local playerHudH = ctx.isPortrait and 54 or (ctx.isUltraCompact and 72 or 76)
  local hudW = math.min(260, math.max(150, math.floor(frame.w * 0.46)))
  local sideRoom = vw - (touch.left or 0) - (touch.right or 0) - 16
  if sideRoom > 80 then hudW = math.min(hudW, sideRoom) end

  local deckX, deckY, deckW, deckH
  local bandY = (nativeBand and nativeBand.y) or (frame.y + math.floor(frame.h * (ctx.isPortrait and 112 or 96) / (ctx.isPortrait and 160 or 144)))
  if nativeBand then
    -- Gen 3 keeps the GBA stage above nativeBand and leaves a black void inside
    -- nativeBand. Always cover nativeBand flush at nativeBand.y, and expand
    -- downward into available space without pushing over the Pokémon sprites.
    deckX = nativeBand.x
    deckW = nativeBand.w
    deckY = nativeBand.y
    if ctx.isPortrait then
      deckH = math.max(nativeBand.h, math.min(220, maxBottom - deckY))
    else
      deckH = math.max(nativeBand.h, math.min(150, maxBottom - deckY))
    end
  elseif ctx.isPortrait then
    deckW = math.max(160, vw - 16)
    deckX = math.floor((vw - deckW) / 2)
    deckY = math.max(safeTop, math.min(bandY, bottomLimit - 96))
    deckH = bottomLimit - deckY
    if deckH > 220 then deckH = 220 end
    if deckH < 96 then
      deckH = math.min(188, math.max(96, bottomLimit - safeTop))
      deckY = bottomLimit - deckH
    end
  else
    deckW = frame.w
    deckX = frame.x
    deckY = math.max(safeTop, bandY)
    local room = math.max(72, bottomLimit - deckY)
    local bandH = math.floor(frame.h * 48 / 144)
    deckH = math.min(room, math.max(bandH, 150))
    local maxTop = frame.y + math.floor(frame.h * 0.42)
    if deckY < maxTop then
      deckY = maxTop
      deckH = math.max(72, math.min(deckH, bottomLimit - deckY))
    end
  end
  if deckY < safeTop then deckY = safeTop end

  local oppX = math.max((touch.left or 0) + 8, frame.x + 8)
  local oppY
  if ctx.isPortrait and (frame.y - safeTop) >= hudH + 12 then
    oppY = frame.y - hudH - 8
  else
    oppY = math.max(safeTop + 4, frame.y + 8)
  end
  local rightLimit = vw - (touch.right or 0) - hudW - 4
  if oppX > rightLimit then oppX = math.max(4, rightLimit) end

  local playerHudX = frame.x + frame.w - hudW - 8
  playerHudX = math.max((touch.left or 0) + 8, math.min(playerHudX, rightLimit))
  local playerHudY = deckY - playerHudH - (ctx.isPortrait and 4 or 8)
  if playerHudY < oppY + hudH + 4 then
    if oppY >= frame.y or (oppY + hudH + 4) <= (deckY - playerHudH) then
      playerHudY = oppY + hudH + 4
    end
  end

  return {
    hudW = hudW,
    hudH = hudH,
    playerHudH = playerHudH,
    deckMargin = 8,
    deckX = deckX,
    deckY = deckY,
    deckW = deckW,
    deckH = math.max(72, deckH),
    oppX = oppX,
    oppY = oppY,
    playerHudX = playerHudX,
    playerHudY = playerHudY,
  }
end

-- Main Draw Orchestrator for Battle UI
function BattleRenderer.draw(game, state, vw, vh, theme, subState, viewport)
  if BattleRenderer.paused then return end
  local adapter = AdapterResolver.resolve(game)
  local battleInfo = adapter:updateBattleInfo()
  if not battleInfo or not battleInfo.isActive then return end

  local ctx = Layout.getContext(vw, vh, viewport)

  local frame = Layout.sceneFrame(vw, vh, viewport)
  local gx, gy, gw, gh = frame.x, frame.y, frame.w, frame.h

  local hudW, hudH, playerHudH, deckMargin
  local deckX, deckY, totalDeckW, deckH
  local oppX, oppY, playerHudX, playerHudY
  local leftBound, rightBound
  local nativeBand = BattleRenderer.consoleBand(game, viewport, vw, vh)
  local handheld = Layout.usesHandheldLayout(ctx, viewport)

  if handheld then
    local geo = BattleRenderer.handheldGeometry(game, ctx, viewport, vw, vh, nativeBand)
    hudW, hudH, playerHudH = geo.hudW, geo.hudH, geo.playerHudH
    deckMargin = geo.deckMargin
    deckX, deckY, totalDeckW, deckH = geo.deckX, geo.deckY, geo.deckW, geo.deckH
    oppX, oppY = geo.oppX, geo.oppY
    playerHudX, playerHudY = geo.playerHudX, geo.playerHudY
    -- Phone portrait letterboxes the cart vertically; landscape letterboxes
    -- horizontally. Doubles placement must stay inside the cart + touch insets,
    -- not the full window, or the second card slides under virtual controls.
    local touch = Layout.touchReserve()
    local frame = Layout.sceneFrame(vw, vh, viewport)
    leftBound = math.max((touch.left or 0) + 8, frame.x + 8)
    rightBound = math.min(vw - (touch.right or 0) - 4, frame.x + frame.w - 8)
  else
    hudW = math.min(260, math.max(160, math.floor(vw * 0.44)))
    hudH = ctx.isUltraCompact and 52 or 62
    playerHudH = ctx.isUltraCompact and 64 or 76
    deckMargin = ctx.isCompact and 8 or 16

    if nativeBand then
      -- Sit in the textbox slot: flush with the field cut, full game width,
      -- down to the bottom of the battle view.
      deckX = nativeBand.x
      deckY = nativeBand.y
      totalDeckW = nativeBand.w
      deckH = nativeBand.h
    else
      -- Total Deck Width clamped to game bounds or comfortable modern width
      totalDeckW = math.min(vw - 2 * deckMargin, math.max(gw, ctx.isPortrait and (vw - 2 * deckMargin) or 680))
      deckX = math.floor((vw - totalDeckW) / 2)

      -- Dock command deck to the player's Pokémon back-sprite baseline (y=96 in 144px canvas space)
      local baselineY = gy + math.floor(gh * (96 / 144))
      deckY = math.min(baselineY - 4, vh - 110)
      deckH = math.max(104, math.min(130, vh - deckY - 14))
    end

    -- 1. Opponent Battler HUD (Top-Left). Wait until the mon is out so Gen 3
    -- intro party-ball trays can sit in the native spot first.
    oppX = math.max(deckMargin, math.min(gx + 12, vw - hudW - deckMargin))
    oppY = math.max(deckMargin, gy + 10)
    playerHudX = math.max(deckMargin, math.min(gx + gw - hudW - 8, vw - hudW - deckMargin))
    playerHudY = math.max(oppY + hudH + 8, deckY - playerHudH - 8)
    leftBound = math.max(deckMargin, gx)
    rightBound = math.min(vw - deckMargin, gx + gw)
  end

  local showEnemy2 = battleInfo.isDouble
    and battleInfo.enemy2
    and battleInfo.enemy2.active
    and battleInfo.enemy2MonOut ~= false
  local showPlayer2 = battleInfo.isDouble
    and battleInfo.player2
    and battleInfo.player2.active
    and battleInfo.player2MonOut ~= false

  local laid = BattleRenderer.layoutDoubleHuds({
    hudW = hudW,
    hudH = hudH,
    playerHudH = playerHudH,
    oppX = oppX,
    oppY = oppY,
    playerHudX = playerHudX,
    playerHudY = playerHudY,
    deckY = deckY,
    left = leftBound,
    right = rightBound,
  }, {
    showPlayer2 = showPlayer2,
    showEnemy2 = showEnemy2,
  })
  hudW, hudH, playerHudH = laid.hudW, laid.hudH, laid.playerHudH
  oppX, oppY = laid.oppX, laid.oppY
  playerHudX, playerHudY = laid.playerHudX, laid.playerHudY

  local hudOpts = laid.compactDouble and { compact = true } or nil
  if battleInfo.enemyMonOut ~= false then
    BattleRenderer.drawOpponentHud(game, battleInfo.enemy, oppX, oppY, hudW, hudH, theme, hudOpts)
    if showEnemy2 then
      BattleRenderer.drawOpponentHud(game, battleInfo.enemy2, laid.opp2X or oppX, laid.opp2Y or oppY, hudW, hudH, theme, hudOpts)
    end
  end

  -- Player HUDs. Draw the partner first so the lead wins a 1px overlap.
  if battleInfo.playerMonOut ~= false then
    if showPlayer2 and laid.player2X then
      BattleRenderer.drawPlayerHud(game, battleInfo.player2, laid.player2X, laid.player2Y or playerHudY, hudW, playerHudH, theme, hudOpts)
    end
    BattleRenderer.drawPlayerHud(game, battleInfo.player, playerHudX, playerHudY, hudW, playerHudH, theme, hudOpts)
  elseif showPlayer2 and laid.player2X then
    -- Lead still sending out / absent, but the partner is already on-field.
    BattleRenderer.drawPlayerHud(game, battleInfo.player2, laid.player2X, laid.player2Y or playerHudY, hudW, playerHudH, theme, hudOpts)
  end

  -- 3. Bottom Interactive Console Deck
  BattleRenderer.lastLayout = {
    deck = { x = deckX, y = deckY, w = totalDeckW, h = deckH },
    moveRects = {},
  }
  local liveText, liveWaiting = BattleRenderer.battleMessageText()
  local showDialog = liveText ~= nil or battleInfo.phase == "messages" or (not battleInfo.phase)
  local panelColor = theme.colors.surface
  local trayColor = theme.colors.bg or theme.bg or { 0.08, 0.09, 0.11 }
  local tileColor = theme.colors.raised or theme.colors.surfaceHigh
  local cardRadius = theme.metrics and theme.metrics.radius.card or 12
  if showDialog then
    local waiting = liveWaiting or battleInfo.waitingForA
    local liveLine = (liveText ~= nil) and liveText or nil
    local cachedLine = (type(battleInfo.message) == "string" and battleInfo.message ~= "") and battleInfo.message or nil
    if nativeBand then
      -- Stay blank until the battle line exists. The command prompt belongs
      -- on the action screen, not in the box before the intro starts.
      local msgText = liveLine or cachedLine or ""
      -- Darker tray, then one fixed lighter card with the same outline as the
      -- command prompt. The line typewrites into that card; its size stays put.
      local pad = 10
      Layout.drawCard(deckX, deckY, totalDeckW, deckH, {
        color = trayColor,
        borderColor = trayColor,
        radius = 0,
      })
      local cardX = deckX + pad
      local cardY = deckY + pad
      local cardW = totalDeckW - pad * 2
      local cardH = deckH - pad * 2
      Layout.drawCard(cardX, cardY, cardW, cardH, {
        color = panelColor,
        borderColor = theme.colors.border,
        borderWidth = 1,
        radius = cardRadius,
      })
      if msgText ~= "" then
        Layout.drawTextWrapped(msgText, cardX + 18, cardY + 16, math.max(80, cardW - 36), {
          font = "title",
          color = theme.colors.heading,
        })
      end
      if waiting then
        Layout.drawButtonHint(cardX + cardW - 124, cardY + cardH - 34, "A", "Close", { primary = true })
      end
    else
      -- Same rule as the Gen 3 console: a dialog with no line yet stays blank.
      -- "What will X do?" belongs on the action menu, not in this box.
      local msgText = liveLine or cachedLine or ""
      Layout.drawCard(deckX, deckY, totalDeckW, deckH, {
        color = panelColor,
        borderColor = theme.colors.border,
        borderWidth = 1,
        radius = cardRadius,
      })
      if msgText ~= "" then
        Layout.drawTextWrapped(msgText, deckX + 18, deckY + 16, totalDeckW - 50, {
          font = "headline",
          color = theme.colors.heading,
          lineHeight = 1.4,
        })
      end
      if waiting then
        Layout.drawButtonHint(deckX + totalDeckW - 120, deckY + deckH - 36, "A", "Close", { primary = true })
      end
    end
  else
    -- The tray is darker than the prompt and the buttons, so the gap and the
    -- outer edge read as a frame instead of more of the same fill.
    if nativeBand then
      Layout.drawCard(deckX, deckY, totalDeckW, deckH, {
        color = trayColor,
        borderColor = trayColor,
        radius = 0,
      })
    end
    local compactDeck = deckH < 130
    local pad = nativeBand and (compactDeck and 6 or 10) or 0
    local gap = nativeBand and (compactDeck and 6 or 14) or 12
    local cx = deckX + pad
    local cy = deckY + pad
    local cw = totalDeckW - pad * 2
    local ch = deckH - pad * 2
    if ctx.isPortrait and totalDeckW < 520 then
      -- Portrait Reflowed Stacked Console Deck
      local isMoveSel = (battleInfo.phase == "move_select")
      local infoH = isMoveSel and ((ch >= 136) and 54 or 38) or (compactDeck and 26 or 32)
      local matrixY = cy + infoH + gap
      local matrixH = ch - infoH - gap

      -- Top Prompt / Move Info Card
      Layout.drawCard(cx, cy, cw, infoH, {
        color = panelColor,
        borderColor = theme.colors.border,
        borderWidth = 1,
        radius = 8,
      })

      if isMoveSel then
        local selIdx = battleInfo.selectedMove or 1
        local curMove = resolveMoveSlot(battleInfo.moves and battleInfo.moves[selIdx], selIdx, battleInfo, game)
        if curMove and curMove.id and curMove.id ~= "" then
          local curMdef = MoveDatabase.getMoveDef(curMove.id, curMove, game)
          local moveName = tostring(curMove.name or (curMdef and curMdef.name) or curMove.id):upper()
          local pwrStr = MoveDatabase.getPowerString(curMdef)
          local accStr = MoveDatabase.getAccuracyString(curMdef)
          local statText = "PWR " .. pwrStr .. "  ACC " .. accStr
          local statW = Layout.textWidth(statText, "tiny")
          local row1Y = cy + (infoH < 50 and 4 or 5)
          local row2Y = cy + (infoH < 50 and 21 or 23)
          local category = MoveDatabase.getCategory(curMove.id, curMdef, game)
          local catLabel = (category == "PHYSICAL" and "PHYS") or (category == "SPECIAL" and "SPEC") or "STAT"
          local catKind = (category == "PHYSICAL" and "warn") or (category == "SPECIAL" and "accent") or "ghost"
          local catW = Layout.textWidth(catLabel, "tiny") + 10
          local nameX = cx + 10
          local statX = cx + cw - statW - 10
          local nameW = Layout.textWidth(moveName, "caption")
          local showCat = (nameX + math.min(nameW, math.floor(cw * 0.45)) + 6 + catW + 6) <= statX
          local maxMoveW = showCat and math.max(48, statX - nameX - catW - 12) or math.max(48, statX - nameX - 8)
          Layout.drawText(moveName, nameX, row1Y, {
            font = "caption",
            color = theme.colors.heading,
            bold = true,
            width = maxMoveW,
          })
          if showCat then
            local catX = math.min(statX - catW - 6, nameX + math.min(nameW, maxMoveW) + 6)
            Layout.drawBadge(catX, row1Y + 1, catLabel, {
              kind = catKind,
              font = "tiny",
              height = 13,
              width = catW,
            })
          end
          Layout.drawText(statText, statX, row1Y + 1, {
            font = "tiny",
            color = theme.colors.textDim,
            bold = true,
          })
          local descText = MoveDatabase.getDescription(curMove.id, curMdef, game)
          if descText and descText ~= "" then
            if infoH < 50 then
              Layout.drawText(descText, cx + 10, row2Y, {
                font = "tiny",
                color = theme.colors.text,
                width = cw - 20,
              })
            else
              Layout.drawTextWrapped(descText, cx + 10, row2Y, cw - 20, {
                font = "tiny",
                color = theme.colors.text,
              })
            end
          end
        else
          Layout.drawText("SELECT A MOVE", cx + 10, cy + 9, { font = "caption", color = theme.colors.heading, bold = true })
        end
      else
        local msgText = battleInfo.message ~= "" and battleInfo.message or ("What will %s do?"):format(battleInfo.player.name or "POKÉMON")
        Layout.drawText(msgText, cx + 12, cy + 8, {
          font = "caption",
          color = theme.colors.heading,
          bold = true,
          width = cw - 24,
        })
      end

      -- Full-Width Matrix
      if isMoveSel then
        BattleRenderer.drawMoveMatrix(cx, matrixY, cw, matrixH, battleInfo, theme, game)
      elseif battleInfo.phase == "target_select" then
        BattleRenderer.drawTargetMatrix(cx, matrixY, cw, matrixH, battleInfo, theme)
      else
        BattleRenderer.drawActionDeck(cx, matrixY, cw, matrixH, battleInfo, theme, {
          tileColor = nativeBand and tileColor or nil,
          game = game,
        })
      end
    else
      -- Command Selection Mode: Left Box (Prompt/Move Details) + Right Box (2x2 Grid)
      local msgDeckW = math.floor(cw * 0.48)
      local consoleDeckW = cw - msgDeckW - gap
      local consoleDeckX = cx + msgDeckW + gap

      if battleInfo.phase == "move_select" then
        local selIdx = battleInfo.selectedMove or 1
        local curMove = resolveMoveSlot(battleInfo.moves and battleInfo.moves[selIdx], selIdx, battleInfo, game)
        local infoY, infoH = cy, ch
        local moveName, curMdef, descText, showTag, pwrStr, accStr, moveType, category
        if curMove and curMove.id and curMove.id ~= "" then
          curMdef = MoveDatabase.getMoveDef(curMove.id, curMove, game)
          moveName = tostring(curMove.name or (curMdef and curMdef.name) or curMove.id):upper()
          moveType = (curMdef and curMdef.type) or curMove.type or "NORMAL"
          category = MoveDatabase.getCategory(curMove.id, curMdef, game)
          pwrStr = MoveDatabase.getPowerString(curMdef)
          accStr = MoveDatabase.getAccuracyString(curMdef)
          descText = MoveDatabase.getDescription(curMove.id, curMdef, game)
          local effTag = MoveDatabase.getEffectTag(curMove.id, curMdef, game)
          if effTag and effTag ~= "" and effTag ~= "None" and effTag ~= "Standard Damage" then
            showTag = effTag
          end
          local descFont = "body"
          local wrapW = msgDeckW - 36
          local lines = wrappedLineCount(descText, descFont, wrapW)
          local descBlock = lines * math.floor(Layout.textHeight(descFont) * 1.3)
          local header = 18 + Layout.textHeight("title") + 34 + (showTag and 28 or 0) + 28
          local need = header + descBlock + 16
          infoH = math.min(ch, math.max(need, 128))
          infoY = cy + math.floor((ch - infoH) / 2)
        else
          infoH = math.min(ch, 96)
          infoY = cy + math.floor((ch - infoH) / 2)
        end

        Layout.drawCard(cx, infoY, msgDeckW, infoH, {
          color = panelColor,
          borderColor = theme.colors.border,
          borderWidth = 1,
          radius = cardRadius,
        })

        if moveName then
          local compactInfo = infoH < 120
          local y = infoY + (compactInfo and 8 or 14)
          local titleFont = compactInfo and "button" or "title"
          local statText = "PWR " .. pwrStr .. (compactInfo and "  ACC " or "    ACC ") .. accStr
          if compactInfo then
            local statW = Layout.textWidth(statText, "tiny")
            Layout.drawText(moveName, cx + 12, y, {
              font = titleFont,
              color = theme.colors.heading,
              bold = true,
              width = math.max(60, msgDeckW - statW - 32),
            })
            Layout.drawText(statText, cx + msgDeckW - statW - 12, y + 2, {
              font = "tiny",
              color = theme.colors.textDim,
              bold = true,
            })
            y = y + Layout.textHeight(titleFont) + 6
          else
            Layout.drawText(moveName, cx + 16, y, {
              font = titleFont,
              color = theme.colors.heading,
              bold = true,
              width = msgDeckW - 32,
            })
            y = y + Layout.textHeight(titleFont) + 8
          end

          local badgeFont = compactInfo and "tiny" or "caption"
          local badgeH = compactInfo and 16 or 20
          local padX = compactInfo and 12 or 16
          local bw = Widgets.drawTypeBadge(moveType, cx + padX, y, {
            height = badgeH,
            font = badgeFont,
          })
          local catKind = (category == "PHYSICAL" and "warn") or (category == "SPECIAL" and "accent") or "ghost"
          Layout.drawBadge(cx + padX + 8 + bw, y, category, {
            kind = catKind,
            font = badgeFont,
            height = badgeH,
          })
          y = y + badgeH + (compactInfo and 6 or 8)
          if not compactInfo then
            Layout.drawText(statText, cx + padX, y, {
              font = "caption",
              color = theme.colors.textDim,
              bold = true,
            })
            y = y + 24
          end
          if showTag and (not compactInfo or y + badgeH + 4 <= infoY + infoH - 4) then
            Layout.drawBadge(cx + padX, y, showTag, {
              kind = "good",
              font = badgeFont,
              height = badgeH,
            })
            y = y + badgeH + (compactInfo and 4 or 8)
          end
          if descText and descText ~= "" then
            local descFont = compactInfo and "tiny" or "body"
            local lineH = Layout.textHeight(descFont)
            if y + lineH <= infoY + infoH - 4 then
              if compactInfo then
                Layout.drawText(descText, cx + padX, y, {
                  font = descFont,
                  color = theme.colors.text,
                  width = msgDeckW - padX * 2,
                })
              else
                Layout.drawTextWrapped(descText, cx + padX, y, msgDeckW - padX * 2, {
                  font = descFont,
                  color = theme.colors.text,
                })
              end
            end
          end
          for idx, providerFn in ipairs(BattleRenderer.moveDetailProviders) do
            HookBoundary.safeRender("move_detail_" .. idx, providerFn, curMove, curMdef, cx, infoY, msgDeckW, infoH, theme)
          end
        else
          Layout.drawText("SELECT A MOVE", cx + 16, infoY + 16, { font = "title", color = theme.colors.heading, bold = true })
        end
      else
        Layout.drawCard(cx, cy, msgDeckW, ch, {
          color = panelColor,
          borderColor = theme.colors.border,
          borderWidth = 1,
          radius = cardRadius,
        })
        local msgText = battleInfo.message ~= "" and battleInfo.message or ("What will %s do?"):format(battleInfo.player.name or "POKÉMON")
        local promptFont = nativeBand and "title" or "headline"
        local wrapW = msgDeckW - 36
        local lines = wrappedLineCount(msgText, promptFont, wrapW)
        local block = lines * math.floor(Layout.textHeight(promptFont) * 1.3)
        local textY = cy + math.max(16, math.floor((ch - block) / 2))
        Layout.drawTextWrapped(msgText, cx + 18, textY, wrapW, {
          font = promptFont,
          color = theme.colors.heading,
        })
      end

      -- Right Console Deck (Matrix 1: Actions, Matrix 2: Moves, Matrix 3: Targets)
      if battleInfo.phase == "move_select" then
        BattleRenderer.drawMoveMatrix(consoleDeckX, cy, consoleDeckW, ch, battleInfo, theme, game)
      elseif battleInfo.phase == "target_select" then
        BattleRenderer.drawTargetMatrix(consoleDeckX, cy, consoleDeckW, ch, battleInfo, theme)
      else
        BattleRenderer.drawActionDeck(consoleDeckX, cy, consoleDeckW, ch, battleInfo, theme, {
          tileColor = nativeBand and tileColor or nil,
          game = game,
        })
      end
    end
  end

  -- 4. Level-Up Stat Box Popup Overlay
  local isStatsBox = (battleInfo.phase == "stats_box" or battleInfo.phase == "stats-box")
    or (state and (state.phase == "stats-box" or state.phase == "stats_box") and state.statsBoxMon)
    or (subState and (subState.isStatBox or (subState.mon and subState.mon.stats and (subState.keepOpen ~= nil or subState.onDone))))
  if isStatsBox then
    local LevelUpStatRenderer = require("mods.omni_ui.renderers.LevelUpStatRenderer")
    local statMon = (state and (state.statsBoxMon or state.statsMon))
      or (subState and (subState.mon or subState.statsBoxMon))
      or battleInfo.statsBoxMon
      or (battleInfo.player and (battleInfo.player.mon or battleInfo.player))
    if statMon then
      LevelUpStatRenderer.draw(game, { mon = statMon }, vw, vh, theme, subState, viewport)
    end
  end

  -- 5. Registered Battle Widgets
  local PublicApi = package.loaded["mods.omni_ui.api.PublicApi"]
  if PublicApi and PublicApi.battleWidgets then
    for wId, wDef in pairs(PublicApi.battleWidgets) do
      if type(wDef) == "table" and type(wDef.render) == "function" then
        HookBoundary.safeRender("battle_widget_" .. tostring(wId), wDef.render, battleInfo, BattleRenderer.lastLayout, theme, game)
      end
    end
  end
end

return BattleRenderer
