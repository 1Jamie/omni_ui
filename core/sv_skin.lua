-- Shared Scarlet / Violet skin. Layout numbers match the old Paldea theme.
-- Each variant supplies one accent. Surfaces, type, and corners stay the same.

local Layout = nil
local function getLayout()
  if not Layout then Layout = require("mods.omni_ui.core.Layout") end
  return Layout
end

local BASE_COLORS = {
  bg          = "#121A2ECC",
  surface     = "#F7F8FA",
  surfaceHigh = "#E7ECF2",
  raised      = "#FFFFFF",
  ink         = "#1A2744",

  border = "#C9D2DE",

  heading     = "#1A2744",
  text        = "#1A2744",
  detail      = "#5C6B82",
  textDim     = "#6D7C93",
  textMuted   = "#8B98AA",
  textInverse = "#FFFFFF",

  hpGreen = "#3CB371",
  hpYellow = "#E2B340",
  hpRed = "#D64545",
  expBlue = "#3D7EE8",
}

local LAYOUT = {
  dock = {
    align         = "right",
    width         = 300,
    marginX       = 24,
    marginY       = 24,
    profileHeight = 72,
    itemHeight    = 44,
    itemGap       = 8,
    footerHeight  = 38,
  },
  dialogue = {
    maxWidth        = 680,
    height          = 118,
    marginBottom    = 24,
    nameplateHeight = 30,
    nameplateAlign  = "left",
    nameplateMargin = 22,
  },
  container = {
    maxWidth     = 820,
    maxHeight    = 520,
    headerHeight = 46,
    footerHeight = 38,
    gap          = 14,
  },
  pokedex = {
    leftWidth      = 320,
    rowHeight      = 40,
    rowGap         = 6,
    portraitHeight = 140,
  },
  bag = {
    leftRatio  = 0.54,
    rowHeight  = 42,
    rowGap     = 6,
    tabHeight  = 46,
  },
  party = {
    cardGap         = 8,
    previewBoxWidth = 58,
    meterHeight     = 8,
  },
  summary = {
    leftWidth      = 240,
    portraitHeight = 138,
    tabWidth       = 106,
  },
  shop = {
    leftRatio  = 0.54,
    rowHeight  = 42,
    rowGap     = 6,
  },
  options = {
    rowHeight = 48,
    rowGap    = 8,
  },
}

local function drawSoftShadow(x, y, w, h, radius)
  love.graphics.setColor(0.08, 0.12, 0.22, 0.10)
  love.graphics.rectangle("fill", x, y + 2, w, h, radius, radius)
end

local function build(opts)
  local colors = {}
  for k, v in pairs(BASE_COLORS) do colors[k] = v end
  colors.accent = opts.accent
  colors.accentDark = opts.accentDark
  colors.accentHover = opts.accentHover
  colors.borderStrong = opts.accent

  local theme = {
    id = opts.id,
    label = opts.label,
    author = "Cartridge Studio",
    version = "1.1.0",
    colors = colors,
    metrics = {
      radius = {
        card     = 10,
        slot     = 8,
        button   = 8,
        badge    = 6,
        modal    = 12,
        dialogue = 12,
        pill     = 8,
      },
      borderWidth = {
        hairline = 1,
        normal   = 1,
        focus    = 2,
      },
      padding = {
        xs = 4,
        sm = 8,
        md = 12,
        lg = 16,
        xl = 24,
      },
      gap = {
        xs = 4,
        sm = 6,
        md = 10,
        lg = 16,
      },
    },
    styles = {
      cardStyle   = "bordered",
      buttonStyle = "rounded",
      badgeStyle  = "tag",
    },
    layout = LAYOUT,
  }

  function theme:drawCard(x, y, w, h, cardOpts)
    cardOpts = cardOpts or {}
    local color = cardOpts.color or self.colors.surface
    local borderColor = cardOpts.borderColor or self.colors.border
    local radius = cardOpts.radius or (self.metrics and self.metrics.radius.card or 10)

    drawSoftShadow(x, y, w, h, radius)

    love.graphics.setColor(color[1], color[2], color[3], color[4] or 0.98)
    love.graphics.rectangle("fill", x, y, w, h, radius, radius)

    if w >= 48 and h >= 24 then
      love.graphics.setColor(self.colors.accent[1], self.colors.accent[2], self.colors.accent[3], 0.95)
      love.graphics.rectangle("fill", x, y, w, 3)
    end

    if cardOpts.border ~= false then
      love.graphics.setColor(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 0.85)
      love.graphics.setLineWidth(cardOpts.borderWidth or 1)
      love.graphics.rectangle("line", x, y, w, h, radius, radius)
    end
  end

  function theme:drawSlot(x, y, w, h, slotOpts)
    slotOpts = slotOpts or {}
    local color = slotOpts.color or self.colors.surfaceHigh
    local borderColor = slotOpts.borderColor or self.colors.border
    local radius = slotOpts.radius or (self.metrics and self.metrics.radius.slot or 8)

    love.graphics.setColor(color[1], color[2], color[3], color[4] or 0.98)
    love.graphics.rectangle("fill", x, y, w, h, radius, radius)

    if slotOpts.border ~= false then
      love.graphics.setColor(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 0.7)
      love.graphics.setLineWidth(1)
      love.graphics.rectangle("line", x, y, w, h, radius, radius)
    end
  end

  function theme:drawButton(x, y, w, h, label, buttonOpts)
    buttonOpts = buttonOpts or {}
    local L = getLayout()
    local kind = buttonOpts.kind or "ghost"
    local isSel = buttonOpts.selected or false
    local radius = buttonOpts.radius or (self.metrics and self.metrics.radius.button or 8)
    local solid = kind == "good" or kind == "primary" or kind == "accent"

    local fill = self.colors.raised
    local textColor = self.colors.text
    local borderColor = self.colors.border
    local borderWidth = 1
    local isBold = false

    if kind == "good" then
      fill = self.colors.hpGreen
      textColor = self.colors.textInverse
      borderColor = self.colors.hpGreen
      borderWidth = isSel and 2 or 1
      isBold = true
    elseif kind == "danger" then
      fill = self.colors.raised
      textColor = self.colors.hpRed
      borderColor = isSel and self.colors.accent or self.colors.hpRed
      borderWidth = isSel and 2 or 1
    elseif kind == "primary" or kind == "accent" then
      fill = self.colors.accent
      textColor = self.colors.textInverse
      borderColor = self.colors.accentDark
      borderWidth = isSel and 2 or 1
      isBold = true
    elseif isSel then
      fill = self.colors.raised
      textColor = self.colors.ink
      borderColor = self.colors.accent
      borderWidth = 2
      isBold = true
    end

    if buttonOpts.color then fill = buttonOpts.color end
    if buttonOpts.textColor then textColor = buttonOpts.textColor end
    if buttonOpts.borderColor then borderColor = buttonOpts.borderColor end

    love.graphics.setColor(fill[1], fill[2], fill[3], fill[4] or 1.0)
    love.graphics.rectangle("fill", x, y, w, h, radius, radius)

    love.graphics.setColor(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1.0)
    love.graphics.setLineWidth(borderWidth)
    love.graphics.rectangle("line", x, y, w, h, radius, radius)

    if isSel and not solid and w >= 16 then
      love.graphics.setColor(self.colors.accent[1], self.colors.accent[2], self.colors.accent[3], 1)
      love.graphics.rectangle("fill", x, y + 6, 3, h - 12)
    end

    if isSel and w >= 28 and h >= 16 then
      local cy = y + h / 2
      local cx = x + 12
      local mark = solid and self.colors.textInverse or self.colors.accent
      love.graphics.setColor(mark[1], mark[2], mark[3], 1.0)
      love.graphics.polygon("fill", cx, cy - 4, cx + 6, cy, cx, cy + 4)
    end

    if label and label ~= "" then
      local fontName = buttonOpts.font or "button"
      local fh = L.textHeight(fontName)
      local textY = y + math.floor((h - fh) / 2)
      local align = buttonOpts.align or "center"
      local extraLeft = isSel and 10 or 0
      local padLeft = (align == "left") and ((buttonOpts.padX or 16) + extraLeft) or extraLeft
      local padRight = (align == "right") and (buttonOpts.padRight or buttonOpts.padX or 16) or 0
      local textW = (align == "center") and (w - extraLeft) or (w - padLeft - padRight - 6)
      L.drawText(label, x + padLeft, textY, {
        font = fontName,
        color = textColor,
        align = align,
        width = textW,
        bold = isBold or isSel,
      })
    end
  end

  function theme:drawBadge(x, y, text, badgeOpts)
    badgeOpts = badgeOpts or {}
    local L = getLayout()
    text = tostring(text or ""):upper()

    local kind = badgeOpts.kind or "ghost"
    local fontName = badgeOpts.font or "tiny"
    local fw = L.textWidth(text, fontName)
    local fh = L.textHeight(fontName)
    local padX = badgeOpts.padX or 8
    local padY = badgeOpts.padY or 3
    local bw = badgeOpts.width or (fw + padX * 2)
    local bh = badgeOpts.height or (fh + padY * 2)
    local radius = badgeOpts.radius or (self.metrics and self.metrics.radius.badge or 6)

    local fill = self.colors.surfaceHigh
    local textColor = self.colors.textDim
    local borderColor = self.colors.border

    if kind == "good" or kind == "loaded" or kind == "on" then
      fill = self.colors.hpGreen
      textColor = self.colors.textInverse
      borderColor = self.colors.hpGreen
    elseif kind == "ready" then
      fill = self.colors.raised
      textColor = self.colors.hpGreen
      borderColor = self.colors.hpGreen
    elseif kind == "warn" or kind == "staged" then
      fill = self.colors.hpYellow
      textColor = self.colors.ink
      borderColor = self.colors.hpYellow
    elseif kind == "danger" or kind == "err" then
      fill = self.colors.hpRed
      textColor = self.colors.textInverse
      borderColor = self.colors.hpRed
    elseif kind == "accent" or kind == "blue" or kind == "primary" then
      fill = self.colors.raised
      textColor = self.colors.accent
      borderColor = self.colors.accent
    end

    if badgeOpts.color then fill = badgeOpts.color end
    if badgeOpts.textColor then textColor = badgeOpts.textColor end
    if badgeOpts.borderColor then borderColor = badgeOpts.borderColor end

    love.graphics.setColor(fill[1], fill[2], fill[3], fill[4] or 1.0)
    love.graphics.rectangle("fill", x, y, bw, bh, radius, radius)

    if borderColor then
      love.graphics.setColor(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1.0)
      love.graphics.setLineWidth(1)
      love.graphics.rectangle("line", x, y, bw, bh, radius, radius)
    end

    local textY = y + math.floor((bh - fh) / 2)
    L.drawText(text, x, textY, {
      font = fontName,
      color = textColor,
      align = "center",
      width = bw,
      bold = true,
    })

    return bw
  end

  function theme:drawScrollBar(trackX, trackY, trackW, trackH, totalItems, visibleCount, scrollOffset, barOpts)
    barOpts = barOpts or {}
    if not totalItems or not visibleCount or totalItems <= visibleCount then return end
    trackW = trackW or 4
    local minThumbH = barOpts.minThumbH or 20
    local thumbH = math.max(minThumbH, math.floor(trackH * (visibleCount / totalItems)))
    local maxScroll = math.max(1, totalItems - visibleCount)
    local curScroll = scrollOffset or 0
    if barOpts.is1Indexed then curScroll = curScroll - 1 end
    curScroll = math.max(0, math.min(maxScroll, curScroll))
    local thumbY = trackY + math.floor((trackH - thumbH) * (curScroll / maxScroll))

    love.graphics.setColor(self.colors.surfaceHigh[1], self.colors.surfaceHigh[2], self.colors.surfaceHigh[3], 0.95)
    love.graphics.rectangle("fill", trackX, trackY, trackW, trackH, 2, 2)

    love.graphics.setColor(self.colors.accent[1], self.colors.accent[2], self.colors.accent[3], 0.9)
    love.graphics.rectangle("fill", trackX, thumbY, trackW, thumbH, 2, 2)
  end

  return theme
end

return { build = build }
