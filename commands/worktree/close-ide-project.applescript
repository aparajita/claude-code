-- Keep this file as plain text. osascript writes the values of the variables back into a
-- compiled .scpt after each run, which leaves the worktree with an uncommitted change.

property pollSeconds : 0.5
property maxPolls : 40
property focusSeconds : 0.5

on run argv
	if (count of argv) is not 1 then
		error "Usage: osascript close-ide-project.applescript <absolute path of the project directory>"
	end if

	set projectDir to item 1 of argv

	if application "IntelliJ IDEA" is not running then return

	-- Keep the bundle identifier of the front app, because a process name can differ from the name
	-- of its app: the process of IntelliJ IDEA is "idea". For a name that matches no app,
	-- `tell application` opens a dialog and waits.
	tell application "System Events"
		set previousAppId to bundle identifier of first application process whose frontmost is true
	end tell

	set failure to missing value

	try
		closeProject(projectDir)
	on error message
		set failure to message
	end try

	tell application id previousAppId to activate

	if failure is not missing value then error failure
end run

on closeProject(projectDir)
	-- IntelliJ IDEA updates its menu bar only when one of its windows gets the focus, so the Window
	-- menu can list the projects of an earlier time. To open a project that is already open gives
	-- the focus to its window.
	do shell script "open -a 'IntelliJ IDEA' " & quoted form of projectDir

	set dirName to do shell script "basename " & quoted form of projectDir
	set menuTitle to waitForMenuTitle(pathTitle(projectDir), dirName)

	if menuTitle is missing value then
		error "The Window menu of IntelliJ IDEA does not list " & projectDir & ", so the project is not closed."
	end if

	tell application "System Events" to tell process "IntelliJ IDEA"
		set frontmost to true
		click menu item menuTitle of menu "Window" of menu bar 1
		delay focusSeconds
		click menu item "Close Project" of menu "File" of menu bar 1
	end tell

	if not waitUntilUnlisted(menuTitle) then
		error "IntelliJ IDEA did not close " & menuTitle & "."
	end if
end closeProject

-- The Window menu shows the home directory as "~".
on pathTitle(projectDir)
	set homeDir to do shell script "echo \"$HOME\""

	if projectDir starts with (homeDir & "/") then
		return "~" & text ((length of homeDir) + 1) thru -1 of projectDir
	end if

	return projectDir
end pathTitle

-- Return the title that the Window menu comes to list, or missing value. The menu lists a project
-- by its directory name, or by its path when another open project has the same name.
on waitForMenuTitle(titleOfPath, dirName)
	repeat maxPolls times
		delay pollSeconds

		tell application "System Events" to tell process "IntelliJ IDEA"
			if exists menu item titleOfPath of menu "Window" of menu bar 1 then return titleOfPath
			if exists menu item dirName of menu "Window" of menu bar 1 then return dirName
		end tell
	end repeat

	return missing value
end waitForMenuTitle

on waitUntilUnlisted(menuTitle)
	repeat maxPolls times
		delay pollSeconds

		tell application "System Events" to tell process "IntelliJ IDEA"
			if not (exists menu item menuTitle of menu "Window" of menu bar 1) then return true
		end tell
	end repeat

	return false
end waitUntilUnlisted
