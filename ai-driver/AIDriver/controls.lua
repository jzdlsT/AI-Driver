-- CSP input only. No key injection or edits to controls.ini.
local C={}
local button
local function makeBinding()
  if ac.ControlButton and ui.KeyIndex then
    button=ac.ControlButton('AIDriver/Toggle',{keyboard={key=ui.KeyIndex.J}})
  end
end
pcall(makeBinding)
function C.binding()
  if button and button.boundTo then return button:boundTo() or '未绑定' end
  return 'J'
end
function C.rebind()
  if button and button.control then button:control(vec2(160,24)) end
end
function C.press(h,foreground)
  local down=false
  if button then down=button:down()
  elseif ac.isKeyDown and ac.KeyIndex then down=ac.isKeyDown(ac.KeyIndex.J) end
  local pressed=down and not h.down
  h.down=down
  return pressed and foreground and not (ac.getUI and ac.getUI().wantCaptureKeyboard)
end
local function raw(a)
  if not ac.getJoystickName(a.id) or ac.getJoystickInstanceGUID(a.id)~=a.guid then return nil end
  local v=ac.getJoystickAxisValue(a.id,a.axis)
  if type(v)=='number' and v>=-1.01 and v<=1.01 then return v end
end
-- Calibrate only at deliberate activation with centered wheel and idle pedals.
-- Device-space deltas avoid confusing virtual commands with human inputs.
function C.calibrate(car)
  if not ac.INIConfig or not ac.INIConfig.controlsConfig or not ac.getControllerSteerValue then return end
  local cfg=ac.INIConfig.controlsConfig()
  if cfg:get('HEADER','INPUT_METHOD','')~='WHEEL' or math.abs(ac.getControllerSteerValue())>.06
    or car.gas>.04 or car.brake>.04 then return end
  local device={}
  for k,section in pairs({gas='THROTTLE',brake='BRAKES',turn='STEER'}) do
    local id=cfg:get(section,'JOY',-1)
    local axis=cfg:get(section,'AXLE',-1)
    if id<0 or axis<0 or axis>7 then return end
    local a={id=id,axis=axis,guid=ac.getJoystickInstanceGUID(id)}
    if not a.guid or a.guid=='' then return end
    a.base=raw(a)
    if not a.base then return end
    device[k]=a
  end
  return device
end
function C.read(device)
  if not device then return end
  local p={}
  for k,a in pairs(device) do
    local v=raw(a)
    if not v then return end
    local scale=k=='turn' and (math.abs(a.base-.5)<.1 and .5 or 1)
      or (a.base<-.8 and 2 or 1)
    p[k]=math.abs(v-a.base)/scale
  end
  return p
end
-- A separate watchdog for low requests at a standstill. Lack of torque
-- during shifts, clutch operation or TC does not prove input failure.
function C.lost(d,c,input,dt)
  local high=input.gas>.35
  local stopped=c.v<.5 and input.gas>.02 and c.gear>0 and not c.disconnected
    and not c.assisted and not d.pit and not d.resumeTime and (input.clutch or 1)>.85
    and input.brake<.01 and not d.finishing and not d.recovery
  if d.time>1.5 and (high or stopped) and c.actualGas<.02 and not d.shift then
    d.failTime=(d.failTime or 0)+dt
    return d.failTime>=.6
  end
  d.failTime=0
  return false
end
return C
