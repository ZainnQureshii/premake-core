-- Test project for premake/premake-core #2741 / PR #2838.
-- The toolset comes from the PM_TOOLSET environment variable (v141, v141_xp, v142, v143).
-- The source includes one header found only through externalincludedirs and one
-- found only through includedirsafter, so the build fails if MSBuild/cl.exe
-- does not see the property Premake wrote.

local ts = os.getenv("PM_TOOLSET")
if not ts or ts == "" then
	error("set PM_TOOLSET to the toolset under test, for example v141_xp")
end

workspace "Validate2741"
	configurations { "Release" }
	architecture "x86"
	location "build"
	-- Pin an SDK the windows-2022 image ships (Windows10SDK.19041) so the v141
	-- build does not fail on an SDK lookup that has nothing to do with #2741.
	-- v141_xp ignores this and uses its own 7.1A SDK.
	systemversion "10.0.19041.0"

project "App"
	kind "ConsoleApp"
	language "C++"
	toolset (ts)
	files { "src/main.cpp" }
	externalincludedirs { "ext" }
	includedirsafter { "after" }
	targetdir "build/bin"
	objdir "build/obj"
