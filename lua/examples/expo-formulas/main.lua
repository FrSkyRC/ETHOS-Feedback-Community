-- Expo Formulas Example
-- Registers the expo formulas of the other brands: the "Expo formula" choice is then
-- shown in the model setup, with Ethos (the default, the same as Jeti) and these formulas

local function init()
  system.registerExpoFormula("Spektrum")
  system.registerExpoFormula("Graupner")
  system.registerExpoFormula("Futaba")
end

return {init=init}
