local function time_prompt_filter()
    local time = os.date("%H:%M:%S")

    local yellow = "\x1b[1;33;49m"
    local reset  = "\x1b[0m"

    clink.prompt.value =
        yellow .. "[" .. time .. "]" .. reset .. " " .. clink.prompt.value
end

clink.prompt.register_filter(time_prompt_filter, 100)