-- Adds the current time, in yellow, at the start of the Cmder prompt.
-- Runs after Cmder's own prompt filter (higher number = runs later).
-- Change the format with os.date codes: "%H:%M" for hours:minutes only.

local clock_color = "\x1b[1;33;49m" -- bright yellow
local reset_color = "\x1b[0m"

local clock_prompt = clink.promptfilter(100)

function clock_prompt:filter(prompt)
    return clock_color .. "[" .. os.date("%H:%M:%S") .. "]" .. reset_color .. " " .. prompt
end
