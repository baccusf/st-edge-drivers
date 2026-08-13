local log = require "log"

local discovery = {}

function discovery.create_device(driver)
  local dni = "smartmi-air-circulator-fan-" .. tostring(os.time())
  local ok, err = pcall(function()
    driver:try_create_device({
      type = "LAN",
      device_network_id = dni,
      label = "Smartmi Air Circulator Fan",
      profile = "smartmi-air-circulator-fan",
      manufacturer = "Smartmi",
      model = "ZLBPKQXHS02ZM",
      vendor_provided_label = "Smartmi Air Circulator Fan",
    })
  end)
  if not ok then
    log.error("Failed to create Smartmi fan device: " .. tostring(err))
  end
  return ok
end

function discovery.handle_discovery(driver, _, _)
  if #driver:get_devices() == 0 then
    discovery.create_device(driver)
  end
end

return discovery
