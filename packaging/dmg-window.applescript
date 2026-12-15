-- Finder window for the drag-install disk image.
-- Placeholders are replaced by scripts/make-dmg.sh from packaging/dmg-layout.env.
on run (diskName, mountDir)
	tell application "Finder"
		tell disk (diskName as string)
			open
			delay 1

			set theXOrigin to __WIN_X__
			set theYOrigin to __WIN_Y__
			set theWidth to __WIN_W__
			set theHeight to __WIN_H__
			set theBottomRightX to (theXOrigin + theWidth)
			set theBottomRightY to (theYOrigin + theHeight)

			tell container window
				set current view to icon view
				set toolbar visible to false
				set statusbar visible to false
				try
					set pathbar visible to false
				end try
				try
					set sidebar width to 0
				end try
				set the bounds to {theXOrigin, theYOrigin, theBottomRightX, theBottomRightY}
				try
					set position of every item to {4000, 240}
				end try
			end tell

			set opts to the icon view options of container window
			tell opts
				set icon size to __ICON_SIZE__
				set text size to __TEXT_SIZE__
				set arrangement to not arranged
			end tell
			set background picture of opts to file ".background:background.png"

			set position of item "个人工具.app" to {__APP_X__, __APP_Y__}
			set position of item "应用程序" to {__APPS_X__, __APPS_Y__}
			try
				set the extension hidden of item "个人工具.app" to true
			end try
			try
				set position of item "OPEN-ME.txt" to {4000, 240}
			end try
			try
				set position of item "personal-tools-log" to {4200, 240}
			end try
			try
				set position of item "LICENSE.txt" to {4400, 240}
			end try
			try
				set position of item "THIRD_PARTY_NOTICES.txt" to {4600, 240}
			end try

			close
			open
			delay 1

			tell container window
				set current view to icon view
				set toolbar visible to false
				set statusbar visible to false
				try
					set pathbar visible to false
				end try
				try
					set sidebar width to 0
				end try
				set the bounds to {theXOrigin, theYOrigin, theBottomRightX - 10, theBottomRightY - 10}
			end tell
		end tell

		delay 1

		tell disk (diskName as string)
			tell container window
				set current view to icon view
				set toolbar visible to false
				set statusbar visible to false
				try
					set pathbar visible to false
				end try
				try
					set sidebar width to 0
				end try
				set the bounds to {__WIN_X__, __WIN_Y__, __WIN_X__ + __WIN_W__, __WIN_Y__ + __WIN_H__}
			end tell
		end tell

		delay 2
		log "Finder layout written for " & diskName & " mounted at " & mountDir
	end tell
end run
