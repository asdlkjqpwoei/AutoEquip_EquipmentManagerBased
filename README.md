# Auto Equip with Equipment Manager

Made by OpenAI.

A mod for Total War: Warhammer 3.

## Dependency

Require subscribe [Equipment Manager](https://steamcommunity.com/sharedfiles/filedetails/?id=3253398688) as dependency

## Feature

1. Save and load equipment preset for every lords and heros. Preset can be access cross-game. One setup, multiple use.
2. Presets are available for all same kind of lords or heros. Ledendary excluded.
3. Apply equipment preset will equip the gears and ancillaries already have. Automatically buy if inventory doesn't have.
4. Automatically apply and equip the preset when recruting the same heros or lords. Ledendary excluced.

## Build requirement

1. cmake 3.25+
2. python 3.10+
3. Lua 5.1.5

## Build Step

```powershell
cmake --preset local
cmake --build --preset check
cmake --build --preset local
```
