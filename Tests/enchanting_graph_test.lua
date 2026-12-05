local FC = {}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Graph.lua"))("FluxLogistics", FC)
FC.Pricing = {
    FormatCopper = function(amount) return amount .. "c" end,
    MaterialUnitPrice = function(node) return node.unitPrice end,
}

local methods = {}
local function region()
    return setmetatable({}, {__index = methods})
end
function methods:CreateFontString() return region() end
function methods:CreateTexture() return region() end
function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:SetWidth(width) self.width = width end
function methods:SetHeight(height) self.height = height end
function methods:GetSize() return self.width, self.height end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:SetText(text) self.text = text end
function methods:GetText() return self.text end
function methods:GetStringWidth() return #(self.text or "") * 6 end
function methods:SetTexture(texture) self.texture = texture end
function methods:SetShown(shown) self.shown = shown end
function methods:IsShown() return self.shown end
function methods:Show() self.shown = true end
methods.Hide = function(self) self.shown = false end
for _, name in ipairs({"SetPoint", "SetScript", "EnableMouse", "EnableMouseWheel", "SetAllPoints", "SetJustifyH",
    "SetWordWrap", "SetJustifyV", "SetTextColor", "SetColorTexture", "RegisterForClicks", "ClearAllPoints", "SetClipsChildren"}) do
    methods[name] = function() end
end
CreateFrame = region

local graph = FC.Graph.New(region(), function(id)
    assert(id == 10940 or id == 3860, "only real item nodes use the item lookup")
    return id == 10940 and "Strange Dust" or "Mithril Bar", id
end)
graph.compact = true
graph.frame:SetSize(320, 220)
local reagent = {itemID = 10940, required = 2, materialCount = "1/2", fullValue = 10, unitPrice = 5}
local description = "Permanently enchant chest armor to increase the Stamina of the wearer by 2."
local effect = {outputKind = "enchant", recipeID = 13510, name = "Enchant Chest - Lesser Stamina",
    icon = 135913, targetLabel = "Equipped: Cloth Vest", children = {reagent}}
local item = {itemID = 3860, required = 4}
local effectPath = FC.Graph.RootPath(effect)
local itemPath = FC.Graph.RootPath(item)
assert(effectPath == "enchant:13510" and itemPath == "3860")

graph:Render(effect, {}, {}, effectPath)
assert(graph.selected == effectPath and #graph.layout == 2 and graph.layout[2].parent == graph.layout[1])
local root, material = graph.cards[1], graph.cards[2]
assert(root.name.text == effect.name and root.icon.texture == effect.icon and root.count.text == "")
assert(root.cost.shown and root.cost.text == effect.targetLabel)
assert(material.name.text == "Strange Dust" and material.count.text == "2"
    and material.cost.text:find("1/2", 1, true) and material.cost.text:find("5c", 1, true))

local described = {outputKind = effect.outputKind, recipeID = effect.recipeID, name = effect.name,
    description = description, icon = effect.icon, targetLabel = effect.targetLabel, children = effect.children}
for _, compact in ipairs({true, false}) do
    graph.compact = compact
    graph:Render(effect, {}, {}, effectPath)
    local oldHeight = root:GetHeight()
    graph:Render(described, {}, {}, effectPath)
    assert(root.description:IsShown() and root.description:GetText() == description and root:GetHeight() > oldHeight,
        "show the effect and leave room for its wrapped text in either chart layout")
    assert(graph.layout[2].y >= graph.layout[1].y + graph.layout[1].height,
        "let the reagent branch start below the taller effect card")
    assert(root.cost.text == effect.targetLabel and not (material.description and material.description:IsShown()),
        "effect text preserves the equipped target and belongs only to the enchant card")

    graph:Render(item, {}, {}, itemPath, nil, nil, "4", {cost = "Cost: 20c", auction = "AH sell: 30c"})
    assert(root.itemName == "Mithril Bar" and root.icon.texture == 3860 and root.count.text == "4")
    assert(root.auction.shown and root.auction.text == "AH sell: 30c" and not root.description:IsShown(),
        "an ordinary item using the recycled card hides the enchant description")
    graph:Render(effect, {}, {}, effectPath)
    assert(root.name.text == effect.name and root.cost.text == effect.targetLabel and not root.auction.shown
        and not root.description:IsShown(), "a recipe without a description restores the normal enchant card")
end

print("Flowcraft renders enchant effects and ordinary items in the same graph")
