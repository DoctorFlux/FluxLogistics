local _, FC = ...

-- The source folder is installed directly in the user's Retail AddOns tree and
-- may be mirrored to another installed client. Match both version and interface
-- from those installed clients; release packages instead pin one explicit target.
local version, build, _, interface = GetBuildInfo()
local triplet = type(version) == "string" and version:match("^(%d+%.%d+%.%d+)") or nil
local targets = {
    [120105] = { version = "12.1.5", flavor = "retail" },
    [120107] = { version = "12.1.7", flavor = "retail" },
    [16001] = { version = "1.60.1", flavor = "forever" },
    [50504] = { version = "5.5.4", flavor = "classic" },
    [30403] = { version = "3.4.3", build = 54261, flavor = "classic" },
    [30405] = { version = "3.4.5", build = 63697, flavor = "classic" },
    [20506] = { version = "2.5.6", flavor = "anniversary" },
    [11509] = { version = "1.15.9", flavor = "era" },
}
local match = targets[tonumber(interface)]
FC.enchantingTarget = match and triplet == match.version and (not match.build or tonumber(build) == match.build)
    and match.flavor or nil
if FC.enchantingTarget then
    FC.target = FC.enchantingTarget
    FC.expectedInterface = tonumber(interface)
else
    FC.target = "unsupported"
    FC.disabled = true
end
