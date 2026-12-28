/// Small programs in Lua that pandoc runs on a document between reading and writing it.
enum Filters {
    static let missing = "WHIRLET-MISSING-PICTURE"

    static let pictures = #"""
-- A picture that isn't on this Mac is replaced with its description; without this, slides would fail. Each one is reported.
function Image(image)
  if not image.src:match('^https?:') then
    local ok, type, data = pcall(pandoc.mediabag.fetch, image.src)
    if ok and data and #data > 0 and (type or ''):match('^image/') then return nil end
  end
  io.stderr:write('WHIRLET-MISSING-PICTURE\n')
  return #image.caption > 0 and image.caption or {}
end
"""#

    static let slides = #"""
-- Makes slides from a document: every heading starts one, and what doesn't fit goes on to the next.
local most, wide = 9, 58  -- Lines on a slide, and letters in a line.

local function lines(text) return math.max(1, math.ceil(pandoc.text.len(text) / wide)) end

local height
local function items(list) local sum = 0; for _, item in ipairs(list) do sum = sum + height(item) end; return sum end
height = function(blocks)
  local sum = 0
  for _, block in ipairs(blocks) do
    if block.t == 'BulletList' or block.t == 'OrderedList' then sum = sum + items(block.content)
    elseif block.t == 'BlockQuote' or block.t == 'Div' then sum = sum + height(block.content)
    elseif block.t == 'CodeBlock' then for line in (block.text .. '\n'):gmatch('(.-)\n') do sum = sum + lines(line) end
    else sum = sum + lines(pandoc.utils.stringify(block)) end
  end
  return sum
end

-- A picture or table fills a slide of its own. So does a formula: apps that can't show it hide all the text around it.
local function alone(block)
  local formula = false
  pandoc.walk_block(pandoc.Div({block}), {Math = function() formula = true end})
  if formula then return true end
  if block.t == 'Table' or block.t == 'Figure' then return true end
  return block.t == 'Para' and #block.content == 1 and block.content[1].t == 'Image'
end

-- Cuts what is too long for one slide. Returns a list of blocks.
local pieces
pieces = function(block)
  local result = {}
  if block.t == 'Para' and #block.content > 1 and #block.content:filter(function(i) return i.t == 'Image' end) > 0 then
    -- Pictures in the middle of text each get their own place.
    local text = pandoc.List()
    local function finish()
      if pandoc.utils.stringify(text):match('%S') then for _, piece in ipairs(pieces(pandoc.Para(text))) do table.insert(result, piece) end end
      text = pandoc.List()
    end
    for _, inline in ipairs(block.content) do
      if inline.t == 'Image' then finish(); table.insert(result, pandoc.Para({inline}))
      elseif #text > 0 or (inline.t ~= 'SoftBreak' and inline.t ~= 'Space' and inline.t ~= 'LineBreak') then text:insert(inline) end
    end
    finish()
    return result
  end
  if height({block}) <= most then return {block} end
  if block.t == 'BulletList' or block.t == 'OrderedList' then
    local part, used, first = {}, 0, 1
    local function finish(next)
      if #part == 0 then return end
      if block.t == 'BulletList' then table.insert(result, pandoc.BulletList(part))
      else table.insert(result, pandoc.OrderedList(part, pandoc.ListAttributes(block.start + first - 1, block.style, block.delimiter))) end
      part, used, first = {}, 0, next
    end
    for number, item in ipairs(block.content) do
      local size = height(item)
      if used + size > most then finish(number) end
      table.insert(part, item); used = used + size
    end
    finish(0)
  elseif block.t == 'CodeBlock' then
    local part, used = {}, 0
    local function finish()
      if #part > 0 then table.insert(result, pandoc.CodeBlock(table.concat(part, '\n'), block.attr)) end
      part, used = {}, 0
    end
    for line in (block.text .. '\n'):gmatch('(.-)\n') do
      if used + lines(line) > most then finish() end
      table.insert(part, line); used = used + lines(line)
    end
    finish()
  elseif block.t == 'Para' or block.t == 'Plain' then
    local part, length = pandoc.List(), 0
    for _, inline in ipairs(block.content) do
      local text = pandoc.utils.stringify(inline)
      if #part > 0 or text:match('%S') then part:insert(inline) end
      length = length + math.max(1, pandoc.text.len(text))
      -- After a sentence, or anywhere if there is none for long.
      if (length > most * wide * 0.5 and text:match('[.!?]$')) or length > most * wide * 0.9 then
        table.insert(result, pandoc.Para(part)); part, length = pandoc.List(), 0
      end
    end
    if #part > 0 then table.insert(result, pandoc.Para(part)) end
  elseif block.t == 'Table' and #block.bodies == 1 and #block.bodies[1].body > most then
    local rows = block.bodies[1].body
    for from = 1, #rows, most - 1 do
      local copy = block:clone()
      copy.bodies[1].body = {table.unpack(rows, from, math.min(#rows, from + most - 2))}
      table.insert(result, copy)
    end
  else return {block} end
  return result
end

function Pandoc(doc)
  local blocks, out = doc.blocks, pandoc.List()
  local title, used, filled = nil, 0, false
  if #blocks > 0 and blocks[1].t == 'Header' and blocks[1].level == 1 and not doc.meta.title then
    title = blocks[1].content
    doc.meta.title = pandoc.MetaInlines(title)
    blocks:remove(1)
    if #blocks > 0 and blocks[1].t ~= 'Header' then out:insert(pandoc.Header(2, title)) end
  end
  local function continue()
    if title then out:insert(pandoc.Header(2, title)) else out:insert(pandoc.HorizontalRule()) end
    used, filled = 0, false
  end
  for index, block in ipairs(blocks) do
    if block.t == 'Header' and block.level <= 3 then
      local after = blocks[index + 1]
      title, used, filled = block.content, 0, false
      -- A heading with only smaller ones below it introduces a part.
      local part = after and after.t == 'Header' and after.level <= 3 and after.level > block.level
      out:insert(pandoc.Header(part and 1 or 2, title))
    elseif block.t == 'HorizontalRule' then
      local after = blocks[index + 1]
      if after and after.t ~= 'Header' then title = nil; out:insert(block) end
      used, filled = 0, false
    else
      if block.t == 'Header' then block = pandoc.Para({pandoc.Strong(block.content)}) end
      for _, piece in ipairs(pieces(block)) do
        local size = alone(piece) and most or height({piece})
        if filled and used + size > most then continue() end
        out:insert(piece); used, filled = used + size, true
      end
    end
  end
  doc.blocks = out
  return doc
end
"""#

    static let tidy = #"""
-- Gives pictures short names, and leaves out sizes and other details that Markdown can only say in HTML.
local names, count = {}, 0

function Image(image)
  if not names[image.src] then
    local type, data = pandoc.mediabag.lookup(image.src)
    if data then
      count = count + 1
      local name = 'picture-' .. count .. (image.src:match('%.%w+$') or ''):lower()
      pandoc.mediabag.delete(image.src)
      pandoc.mediabag.insert(name, type, data)
      names[image.src] = name
    end
  end
  return pandoc.Image(image.caption, names[image.src] or image.src)
end

function CodeBlock(block)
  if #block.classes > 0 then return nil end
  local fence = '```'
  while block.text:find(fence, 1, true) do fence = fence .. '`' end
  return pandoc.RawBlock('markdown', fence .. '\n' .. block.text .. '\n' .. fence)
end
"""#
}
