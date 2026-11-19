-- Offline test runner for the Literotica plugin.
-- Run from the plugin root:  lua5.1 tests/run.lua
package.path = "./tests/stubs/?.lua;./tests/stubs/?/init.lua;./tests/?.lua;./?.lua;" .. package.path

local Runner = require("runner")
return Runner.run()
