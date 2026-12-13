# Islet release notes

Newest first. `peninsula release` publishes the section for that version as the GitHub release notes and dates its
heading, so add the section (as `## <version> (unreleased)`) before releasing. Ideas and bugs found while testing go into the next version.

## 2.0 (unreleased)

A redesign that makes the notch feel like part of macOS: new Controls, smoother motion everywhere, Messages you can read even when nothing is unread, and the real app icons for iPhone notifications. Battery: see what the charger is doing when you plug in, turn on Low Power from the low-battery alert, know when your accessories run low, and see your battery and screen use over the last day and ten days.

**New**

- **New Controls.** The panel's top corners became ears: the clock on the left, and the update arrow, Shazam and the battery on the right. Wi-Fi, Bluetooth and AirDrop sit as rows on the left. On the right, Now Playing has a tile with the cover, the full name over two lines, the artist and a big play/pause button, above Screen Mirroring and Messages. Every name fits in full. Pages open out of the tile you pressed and fly back into it, with Back in the left ear.
- **Motion like the rest of macOS.** Everything moves on the same set of springs. Buttons press in, symbols bounce, and panels arrive with a soft blur instead of a cut.
- **A notch that moves as one piece.** The island opens and closes in one continuous motion. Change your mind halfway and it turns around from where it is, at the speed it was going. Closing, it swells a little into the notch and settles, with no second step. What's inside appears as the island makes room for it, nearest the camera first, instead of on a timer. Motion is timed to your screen's refresh, so it's just as smooth at 120 Hz.
- **Play and pause always in the same place.** On the Now Playing page, every app (Music, Spotify, Podcasts, a browser) has the same three wide buttons under the song: Back, Play or Pause, Forward. In Music and Spotify, shuffle and repeat sit beside the name with previous and next.
- **A scrubber you can grab.** The Now Playing timeline swells when the pointer comes near it, grows again while you drag, and settles back with a small bounce.
- **Messages, any time.** The Messages tile opens your recent conversations even with nothing unread, and a conversation shows as bubbles with Open in Messages. A message banner offers Show conversation and Open.
- **iPhone notifications show the app's own icon.** A notification from your iPhone shows the icon of the app that sent it, with a small iPhone in the right ear so you know where it came from. Dynamic Peninsula looks the icon up once by the app's name in Apple's App Store and keeps it. Without internet, it looks as it did before.
- **Swipes you can feel.** Swiping up or down now follows your fingers: the island stretches open or folds in as you go, the trackpad clicks at the point where it will happen, and nothing happens until you lift, so you can always change your mind. A quick flick works too. Skipping songs and pulling in Shazam tick the same way, and a swipe that starts off the island, or drifts sideways, no longer sets anything off.
- **Skipping songs feels physical.** Swiping left or right over a song now takes about 2 cm on the trackpad, measured from your fingers themselves, so a quick swipe doesn't skip sooner than a slow one. The island leans toward your fingers as you pull and springs back when you let go. Once the song changes, the new cover slides in from that side, and its name and the app icon come back together as soon as the new song is playing. The old song's name no longer flashes back for a moment first.
- **No more flashes in passing.** Sweeping the pointer across the notch on the way to a menu no longer pops up quick info; slowing down on it still shows it straight away.
- **Bluetooth settings in the notch.** Hover a device on the Bluetooth page and click ⓘ for its own page: each earbud's and the case's charge, Connect or Disconnect, Forget This Device, and its firmware, serial number and address (click one to copy it). Mice, keyboards and trackpads link to their own settings. New devices nearby show up while the page is open, and Connect pairs them, showing a code to type or compare when the device asks for one.
- **Type a Wi-Fi password in the notch.** When a network needs a password (or the one you typed was wrong), the notch no longer just shows the error and goes away. A second in, it says "Hover to enter the password". Point at it and it opens into a small card with the password field ready to type in (and a username field for work networks), Join and Cancel. Return joins and Esc cancels. A wrong password shakes the field and keeps the card open, and once you're on, it shows "Connected to" the network as usual. Moving the pointer away never loses what you typed.
- **The charger alert slides out of the notch.** When you plug in, the battery and the percentage slide out from under the notch with its edges as it opens, and slide back under as it closes.
- **Timers in the notch, from Spotlight.** Type "timer" in Spotlight, pick Start Timer, type how long, and the countdown runs in the notch like the iPhone's timer in the Dynamic Island: an orange ring and the time left. Hover it to pause or cancel. When it ends it plays a sound until you press Stop (or Repeat). It works from Shortcuts and Siri too, and from the notch's own search: type "timer 10 min".
- **Hover for more.** Keep the pointer on a Wi-Fi change to see how strong the signal is, or on the plug-in alert to see the charger's details.
- **Face Unlock finishes like Face ID.** When it recognizes you, the corners round off into a ring that spins like a bubble, a check draws inside it, and the circled check flies to the left of the notch while the padlock opens.
- **Touch ID, right above the key.** On the lock screen, a small Touch ID tile sits at the bottom of the screen just above the Touch ID key, so you know you can open the Mac with your finger. Touch the key and the print lights up; when it opens the Mac, the print fills green, turns into the same spinning ring and check, and the notch opens the padlock. It only shows when Touch ID can open the Mac right then (not after a restart, or with the lid closed). Every way of unlocking, including your password, now ends on the same green circled check.
- **When Face Unlock pauses, you know why.** If your login password changes, the lock screen refuses the old one and Face Unlock stops typing it. Now the notch says so on the lock screen ("Face Unlock paused · Type your password") instead of waiting for a scan that never comes, and Settings > Face Unlock shows a password field right at the top: type your current password, press Resume Face Unlock, and it's back.
- **A launch animation.** When Dynamic Peninsula opens, the notch breathes out once. It can be turned off in Settings > General.
- **Speed test and updates you can watch.** The speed test shows a gauge and the ping in the notch while it runs. An update's bar ends in a green check, or a red cross with a shake if it fails.
- **A new menu bar icon.** An island hanging from the menu bar, which breathes when Dynamic Peninsula opens.
- **A new Battery panel.** The charge, health, cycles and temperature at a glance at the top.
- **Settings.** Each feature has its coloured icon, pages slide in, the Notch page shows a preview of what you pick, and Settings > Battery can turn off the low-battery and accessory alerts.
- **The charger's details.** The charger's watts and when the Mac will be charged ("60 W charger · Reaches 85% in 47 min", or "Fully charges in 1 hr 10 min" with no charge limit, or when macOS charges past the limit to calibrate the battery). If macOS hasn't worked out the time yet, Dynamic Peninsula estimates it from the power going into the battery. A charger too weak for the Mac shows "Slow charger" in yellow. Keep the pointer on it to keep it open.
- **Turn On Low Power from the 20% alert.** When the battery reaches 20% and Low Power Mode is off, the alert has a Turn On Low Power button. The first time, macOS asks for your password once, as the Energy Mode switch does.
- **Low-battery alerts for your accessories.** When AirPods, a mouse, a keyboard or another Bluetooth accessory drops to 20% and again at 10%, a card under the notch shows it with its charge in red.
- **Battery and screen use over 24 hours and 10 days.** The battery stats now have Last 24 Hours and Last 10 Days, like System Settings: the battery level and screen-on time each hour, or the battery used and screen-on hours each day. Dynamic Peninsula now keeps ten days of history, so the 10-day view fills in over the first ten days.
- **Search does more.** Type a control and press Return: "wifi off", "dark mode", "volume 30", "airpods", "low power on". The island shows the result. Convert units and count days offline: "10 km in mi", "72 F in C", "days until Dec 25". Xcode projects and Swift packages show as projects and open in Xcode. "storage", "cpu" and "clean up" jump to Stats. With nothing typed, search shows your recent files under your recent apps.
- **Search moves like the rest of the app.** The selection glides from row to row, results arrive one after another, and the result you open presses in with a small bounce.
- **Apps Using Significant Energy.** The battery stats list the apps using a lot of energy, as macOS's own battery menu does, so nothing is lost when Dynamic Peninsula's battery replaces macOS's in the menu bar.
- **A new Stats panel.** CPU, GPU and Memory as rings, live Power and Network tiles (download and upload, measured on the Mac), the Storage card, and Temperature and Fans. Every ring, tile and card opens its own page, with new Power, Network and Temperature pages. Point at any chart on a page to read the time and value there. A page taller than the screen scrolls.
- **Storage and cleanup.** The Storage page shows your disk the way System Settings splits it, and a ring of the space you can get back. One Clear card lists exactly what it deletes (app caches and old logs, plus build data and package caches on Macs with developer tools), says they're deleted for good and rebuild by themselves, and asks once before it does. Everything else is one line each (large files, unused apps, old downloads, the Trash, and app data such as simulators and emulators when there are some) that opens its own page. Your own files are never cleared in one click: you pick them on that page and they go to the Trash. It never touches macOS's files, an open app's data, or anything changed in the last hour. Other drives can be ejected from the page, and everything cleaned is listed for 30 days.
- **Low-space alert (optional).** Turn it on in Settings > Mac Stats and the notch tells you when less than 10 GB is free, offering the biggest thing that's safe to clear.
- **Charging rules.** Settings > Battery can change your Mac's charge limit to suit where you are and when. Overnight holds at 80% and charges the rest so it's full when you get up. Home holds lower on your home Wi-Fi networks or near a home spot you set, with a different limit on weekends if you like. Away has its own limit. The rules use macOS's own charge limit (80 to 100%), so Battery settings always shows what's set, and your usual limit comes back when rules are off or Dynamic Peninsula quits. The notch says when a rule starts holding, and the battery page shows the rule with Charge to Full Now.
- **Wi-Fi network details.** Point at a saved network on the Wi-Fi page and an ⓘ pops in. It opens the network's own page: its IP address, router, DNS, IPv6, the Mac's Wi-Fi address (marked when it's a private one), security, channel, Wi-Fi standard, signal, noise and link speed. Click any of them to copy it. The page also has Renew Lease and Forget This Network, which asks before it forgets. Known Networks, next to Wi-Fi Settings at the bottom of the page, shows every network your Mac has saved. Renew Lease and Forget use Dynamic Peninsula's helper, the same one the fans use. Auto-Join, Private Wi-Fi Address, Limit IP Address Tracking and Low Data Mode stay in Wi-Fi Settings, because macOS only lets its own apps change them.
- **Power, part by part.** The Power page shows where the Mac's power goes: CPU, GPU, memory, the Neural Engine and the rest of the Mac, each with its share of a bar. Point at a reading for more (the CPU splits into performance and efficiency cores). A line says whether the power is coming from the battery or the charger, and how much is going into the battery. New: the energy the Mac has used since Dynamic Peninsula opened, in watt-hours, split between battery and charger, with its average. Switch to Last 24 Hours or Last 10 Days for a bar an hour or a day, saved on the Mac so it lasts through quitting, updates and restarts. It keeps counting with the screen off, and a sleep on battery is counted from the battery level before and after. Only parts your Mac measures get their own reading.
- **Fan profiles.** Temperature and fans are now one page, opened from either row of the Stats panel, with four profiles. Automatic leaves it all to macOS. Quiet turns on Low Power Mode, so the Mac makes less heat and the fans rarely need to start. Cool starts the fans as soon as the CPU reaches 50°C and has them at full speed by 75°C, and its Chill setting never lets them stop and has them at full speed by 65°C (shown in your Mac's temperature unit). Cool also has an optional "Also use High Power" switch on Macs that have it. Manual sets one speed, with full speed at the slider's end. Whatever a profile changes in Energy Mode goes back when you pick another one or quit, and changing Energy Mode yourself ends it. Quiet and Cool carry on after a restart of Dynamic Peninsula. Cool and Manual need fan control turned on, as Manual did.
- **More for the fans.** Cool now keeps the fans at their lowest speed and Chill at about 3,000 rpm, both rising from there. Auto picks the profile for you: Cool while apps you choose are open, Chill on the power adapter, Quiet on battery. Get ahead of heat starts the fans as soon as the chip gets busy. Keep cool can follow the case you touch instead of the chip. Fan limit keeps the fans under a speed you choose, all the time (say, for a long job overnight) or at set times and while the mic or camera is on. The fans' loudness is shown too, and can go in the menu bar.
- **See inside your Mac.** On a MacBook with Apple silicon, the Temperature & Fans page now shows a drawing of the Mac's insides: the board, chip, storage, battery, fans and ports, traced from teardowns and X-rays. Every part with a sensor is coloured live by its temperature. On a MacBook Pro you can watch the air come in through the side vents, cross the battery, pass through the fans and leave out the back, warming as it goes. It moves faster and thicker as the fans spin up. Point at a part to see its reading, or at CPU, GPU or SSD to find their parts. When you open the page the drawing starts grey, each part fades to its colour as its reading comes in, and the fans spin up as the air flows in. Nothing moves or is read while the panel is closed. Colours glide between readings, and heat spreads the way it does inside the Mac: when the chip warms, the heat pipe warms first over the chip and then out toward the fins until it runs nearly as hot as the chip, and the air only warms where it crosses fins that have warmed.
- **One-fan MacBook Pros.** The 14″ MacBook Pro with an M3, M4 or M5 gets its own drawing on the Temperature & Fan page, with its single fan on the left, and Mac Stats says "fan" instead of "fans" wherever it means the one fan.
- **One sheet of glass for the menu bar panels.** The Stats and battery panels are a single pane of Liquid Glass, like Control Center: what's on them is flat, with no glass on top of glass. Every section of the battery panel sits on its own tile, and Energy Mode, the usage range and the fan profiles share one switch with a solid white knob.
- **Read the battery charts.** Point at Battery Level or Screen On Usage in the battery panel to see the time and reading there, as on the Stats pages.

**Removed**

- **Focus.** Newer macOS no longer tells other apps which Focus is on, so Dynamic Peninsula stopped showing the wrong one: the Focus icon, the Focus notice in the notch, the Focus switch in Settings and the typed "focus" commands in search are gone. Full Disk Access is no longer asked for Focus.

**Fixes**

- The fan helper no longer outlives an update. It used to keep running the old version for up to a minute after Dynamic Peninsula was replaced; it now hands the fans back and quits within seconds, and the new version starts its own.
- Fan control works again after the fans were handed back to macOS. Handing them back could leave them stopped and stuck, so macOS didn't run them and every later change of profile or speed failed with "macOS didn't hand over the fans" or "Dynamic Peninsula stopped answering". The helper now hands the fans back properly and frees them if they're found stuck.
- The Stats panel's Fans row reads "Off" when the fans are stopped, not "Off · Off rpm". The menu bar's temperature follows your Mac's temperature unit, as the panel does.
- **Dragging a slider out of the panel closed it.** Dragging volume, brightness or the timeline past the panel's edge no longer starts it closing while you still hold the button.

- **Dynamic Peninsula's own cache grew with every update.** macOS kept a compiled copy of the face models for each version installed, up to hundreds of MB. Old copies are now removed when a new version first opens.
- **The menu bar temperature disappeared when the Mac sat idle**, and came back only once the Stats panel was opened. With every core asleep the chip's sensors give no reading for a moment; the last real temperature now stays until they read again.
- **The menu bar battery stayed white at 20%.** It now turns red at 20% on battery, like every other battery in the app.
- **The battery in the Battery panel looked dim.** It is now the menu bar battery drawn bigger: a solid white charge (black on light glass), green while charging, red at 20%, yellow in Low Power Mode, with the same bolt or plug.
- **The charge limit could disappear on battery.** macOS sometimes doesn't list it while the Mac is unplugged; the last limit seen is now kept until you're back on the charger.
- **The AirPods case card is more reliable.** It no longer blinks off and on when you move the case in your hand, and a card you swiped away stays away until you close the lid. A full earbud sitting in the case no longer shows as taken out, and AirPods in your ears near the Mac can't bring up the card. Taking an earbud out right after opening the lid no longer leaves the card showing it in. The exact percentages from macOS now reach the card once the AirPods connect, instead of usually staying rounded to the nearest ten, and old figures macOS still remembers (like the case's charge from hours ago) are no longer shown. The card asks less of the Mac while it opens, and the scan pauses while another user is logged in on screen.

## 1.7.6 (2026-11-30)

See what's new before you update, bigger controls for videos and podcasts, your Mac's exact specs, connections you can cancel, and an AirPods card only for the AirPods you add.

**New**

- **Bigger Now Playing controls for videos, podcasts and other non-music players.** In a browser or any player other than Music and Spotify, the name now runs the whole width beside the cover and wraps to a second line instead of being cut off. Play and pause moved down between back and forward, and all three are now wide labelled buttons (Back, Pause, Forward) that are much easier to hit. Players with their own previous and next track keep those beside the name. Music and Spotify are unchanged.
- **See what's new before updating, right in the notch.** A new version shows a blue arrow to the right of the camera. Clicking it opens an Update page with the version, its main changes, and the Update and Restart button; it no longer installs straight away. With music and a Focus both on, Shazam's button makes room for it until you update (swiping over the idle notch still starts Shazam).
- **Updates have their own card in Settings.** A new version no longer counts as something that needs attention. The Dynamic Peninsula page shows what's new with Install and Restart, then the progress while it installs, or what went wrong with Try Again. The sidebar shows the new version beside Updates, and that page has the full release notes.
- **Your Mac's exact specs in Stats.** Under its title, the CPU page names the chip and its cores ("Apple M4 Pro", 8 performance and 4 efficiency), the GPU page its cores, Metal version and ray tracing, the Memory page how much there is, its type and maker (so the figure at the top is now just what's in use), and the Fans page how many there are and their speed range.
- **Cancel a connection that's taking too long.** While a Wi-Fi network, a phone's hotspot or a Bluetooth device is connecting, its row has a Cancel button (on the password page, Cancel stops the join and keeps what you typed). You can pick something else straight away. macOS can't be stopped halfway through a connection, so if it connects after you cancel, it's disconnected again.

**Fixes**

- **Someone else's AirPods could bring up the AirPods case card.** It now only appears for AirPods you add. In Settings, on the Dynamic Peninsula page, click Add AirPods… under AirPods case, then open and close your case next to the Mac. Remove takes a pair off the list. **This update clears the AirPods case settings for everyone: the feature is on, even if you had turned it off, with no AirPods added, so add yours once to see the card again.** The card goes by the exact pair, not the model, so someone else's AirPods Pro next to yours are ignored. AirPods need to be paired with the Mac to be added.
- **The Sound page's outputs were cramped.** The list had room for barely one output, the last one was cut off by the bottom of the island, and Sound Settings… pressed against the first row. The page is now as tall as the Wi-Fi and Bluetooth pages, and Sound Settings… sits at the bottom right as it does there.
- **The unread message count could disappear while an update was waiting.** The update icon took its room beside the camera.
- **A hotspot phone's battery showed one bar too many.** A phone at 41% showed three bars and one at 64% showed four; they now show two and three. The phone reports its battery to about the nearest quarter, and the icon now shows exactly what it reports.
- **The speed test's result says more, and says why it failed.** Next to the ping it now shows the ping while the connection was busy ("47 ms  (busy 84 ms)"), so it matches the ping you watched during the test. The figures are read exactly as macOS measured them instead of from its printed summary. A failure says why: not connected to the internet, Apple's test server can't be reached, or the network needs you to sign in. A test that gets nowhere now gives up after 15 seconds instead of 40. Speeds on Wi-Fi vary a lot from one test to the next (130 to 198 Mbps in a row on the same network), so run it a couple of times.
- **The Wi-Fi page could take a few seconds to show the network you're on.** If the Mac joined a network since the page last looked, it didn't show as connected until the list finished refreshing. The connected network now shows at the top as soon as the page opens, with its live signal, and an old list is replaced straight away by what macOS already knows while the fresh scan runs.
- **"LTE" was split over two lines on the Wi-Fi page.** On a phone's hotspot, the network beside the signal bars broke into "LT" and "E" even with room to spare. It now stays on one line, and only a very long network name is shortened.

## 1.7.5 (2026-11-27)

Copy sign-in codes from the notch, watch a speed test as it runs, see your phone's signal and battery on its hotspot, and quick info with room for long names.

**New**

- **Copy sign-in codes from the notch.** A notification with a verification code (a text from your bank, Apple, Google's "G-123456" and so on) shows a "Copy 123456" button on its card when you hover it, and in the notification list. A click puts the code on the clipboard; the notification stays so you can still open it.
- **The stats panel is called Stats.** Its title in the top left said "Mac".
- **Your phone's signal and battery while on its hotspot.** Connected to an iPhone's Personal Hotspot, the Wi-Fi page shows the phone's cellular bars, its network (5G, LTE) and battery beside the network, as it already did for phones you hadn't joined yet. Quick info shows them too, a moment after you hover (the Mac asks the phone over Bluetooth). The phone only tells the Mac which quarter its battery is in, so the icon shows that quarter's top: a phone at 80% looks nearly full.
- **Watch the speed test as it runs.** The notch shows the download climbing, then the upload, and the ping right now (while the connection is busy, so it's higher than the idle ping in the result), while a glowing bar fills along its bottom edge: blue while it measures the download, purple for the upload. The Wi-Fi page shows the same figures as they come. The test now measures download and upload one after the other, so each gets the connection to itself.
- **"Test speed again" has room.** The speed test's button moved under Disconnect, so it can say "Test speed again" instead of "Again".
- **Quick info gives names room.** Wi-Fi and Bluetooth now each get their own line (quick info grows taller, not wider), so long names like "Marco's iPhone Duo" and "Marco's AirPods Pro" show in full instead of being cut off.

**Fixes**

- **The brightness slider didn't follow auto-brightness.** It showed the brightness from when the panel opened. While the panel is open it now moves as macOS changes the screen's brightness by itself.
- **Volume changed outside the keys didn't show.** Only the volume keys reached the notch. The notch now follows the volume itself, so a change from Control Center, the menu bar, another app or the iPhone shows there too. Changing it with AirPods still shows in macOS's own display in the top right, and only there: macOS doesn't let that one be hidden, so the notch stays out of the way rather than showing it twice.

## 1.7.4 (2026-11-25)

Face Unlock's blink, smile or head-turn challenge now has to be done by your face, and the Now Playing page is redesigned.

**New**

- **Now Playing redesign.** The cover and song take one short block, with the scrubber under the title, and the empty space at the bottom is used. Right under the header a strip of small pills shows what is on: Wi-Fi (the network's name), Bluetooth (the connected device), AirDrop (Contacts or Everyone), Mirroring (the iPad, when connected) and the battery. They're blue when on and grey when off, and a tap opens that control's page. Below the song a row of buttons adds shuffle, back 15 s, forward 15 s and repeat (off, all, one in Music; off and on in Spotify, which can't script repeat-one) in Music and Spotify, read from and set in the app itself (macOS asks once for permission to control each); shuffle and repeat light up with the app's own state. Other players get back and forward only. In a browser (Safari, Chrome, Firefox, Zen, Arc and so on) the row is just back 10 s and forward 10 s (and only play beside the title, no previous or next track), since a web player doesn't take shuffle or repeat, and the scrubber (whose time browsers report wrongly) gives way to the website it plays from, read from the browser's window titles (for example YouTube, then Zen). There is no Like button: the media adapter can't send it.
- **Quick info shows with music swiped away.** Hovering the idle notch while music plays but is hidden now shows the time, battery, Wi-Fi and Bluetooth with the album's glow along the bottom edge, instead of only the glow.
- **See the Wi-Fi password you are typing.** An eye button beside the password field on the Wi-Fi page shows it in plain text, and hides it again.
- **The Wi-Fi list stays fresh.** The page scans again every 15 s while it is open, and the bottom left shows a refresh button and how old the list is ("Updated 12 s ago"). Before, the list was made once when you opened the page and then went stale.

**Fixes**

- **"Isn't in range" for a network that was in the list.** Joining asked macOS for the network by name, which comes back empty for some networks (a guest network, some 5 GHz channels) or while another scan is running. When that finds nothing it now looks through a full scan and what macOS had already seen, and tries three times before giving up.
- **Forward 10 s in a browser reset the video to the start.** A browser sometimes sends an update without the elapsed time or length, and the skip took the missing time for 0. A missing time now keeps the last known one, and when the position is truly unknown the skip uses the player's own skip command instead.
- **A photo could bring up the challenge for someone else to do.** The photo matched, the blink was asked, a different face blinked, and the photo went back in front of the camera to unlock. The challenge now only counts frames that match your face (a turned head is allowed a score up to 0.2 lower), and a few frames in a row that aren't you wipe its progress, so the same face has to match before, during and after.

## 1.7.3 (2026-11-25)

A crash fix, a Face Unlock fix for backlit rooms, and a Mac Stats panel that goes calm sooner.

**Fixes**

- **Locking with the power button crashed the app.** Getting the camera ready for Face Unlock asked it for a frame rate it can't do, and the camera ended the app. It now asks only for what the camera supports. Closing the lid was not affected.
- **Face Unlock refused you with a bright window behind you.** The camera exposes for the window and your face goes dark, and the check for a photo or screen then took it for a fake. A face much darker than the room behind it now counts as harsh light: it isn't refused for that, and you're asked to blink instead.
- **Mac Stats panel goes calm sooner.** With the pointer still, the panel stops animating after 3 seconds instead of 8, which lowers its cost further. Moving the pointer over it wakes it straight away.

## 1.7.2 (2026-11-25)

A speed test in the Wi-Fi panel, a roomier header, a smarter updater, instant Face Unlock in the dark, and a stability and efficiency pass over the whole app.

**New**

- **Wi-Fi speed test.** Press Run speed test in the connected network's row to see download, upload and latency. Move the pointer away and the notch keeps showing that it's running, like it does while updating, then shows the results for a few seconds before it collapses.
- **Face Unlock in dark rooms.** When the room is dark, the display glow turns on at once instead of after a delay.

**Changed**

- **Roomier header.** The Focus pill moves to the right, the battery is never cut off, the notch no longer animates when Focus changes (the pill still shows the active Focus), and the "Controls" label is gone from the chin.
- **More room in Wi-Fi and Bluetooth.** The on/off switch now sits in the top bar beside the back arrow, so the big header row is gone and more networks and devices fit.
- **Updates go straight to the latest version.** Skipped versions are no longer installed one at a time, and What's new shows the notes for every version you skipped.

**Fixes**

- **Face Unlock.** A second scan can no longer start on top of the first, closing Settings releases the camera, enrolment can't get stuck, and the dark-room check no longer misfires on a just-started camera.
- **Lock screen.** An open panel now closes when the Mac locks or a scan starts.
- **Fans.** Turning Mac Stats off hands the fans back to macOS.
- **Updater.** Finds the release under GitHub's real file name, copies the new app beside the old one before swapping, verifies the download, and no longer lets a finished check overwrite an install in progress.
- **Wi-Fi.** One scan at a time, the network list survives a failed scan, a hotspot join is no longer cut short, and the speed test cancels cleanly.
- **Shazam.** A cancelled listen can no longer leave the next one's microphone open.
- **Messages and notifications.** Notification Center calls time out instead of freezing the notch, a faster unread query, and a failed read keeps the last good state.
- **Search.** Spotlight hand-off only types once Spotlight is up; file results are no longer lost past the cap.
- **Brightness keys** pass through when the notch screen can't be driven, and Mute works on outputs without a mute switch.

**Lighter**

- The AirPods case watcher scans Bluetooth only while the feature is on.
- The island animation follows the display's refresh instead of a free-running 120 Hz timer.
- Mac Stats reads only what's on screen, pauses with the display, and its lists, formatters and graphs cost less.
- Power flow, charge animation and the title marquee stop animating when nothing moves.
- The Settings window is released when closed; the menu bar width check and Emoji watcher no longer poll constantly.

## 1.7.1 (2026-11-24)

Stability and polish: a new AirPods card, faster and longer-range Face Unlock, and a much lighter Mac Stats panel.

**New**

- **AirPods case card.** Open an AirPods case beside the Mac and the notch shows the earbuds and the case. Each has its charge (the exact figure macOS reports) and a bolt while it charges. Take an earbud out and it parts from the other, with its own charge. Your AirPods' name is shown, and only a case within about two feet counts. It can be turned off under Features.
- **Open in Messages.** Message notifications now offer Open in Messages and View in place of Mark as Read.
- **Pick each part's colour.** In Settings > Mac Stats, choose from 16 colours for the efficiency cores, performance cores, GPU and memory. They apply to the menu bar and the panel.
- **Choose which stats warn.** Each stat has its own switch for turning yellow or red.
- **Page transitions and an intro in Mac Stats.** Pages drift as they change, and the overview's bars and graphs grow in each time it opens.

**Face Unlock**

- Works from further away: 720p capture, and a face counts from 11% of the frame's width.
- Faster in bright light, and the display stays awake while a scan runs.
- New setting, "Get the camera ready when locking", about half a second faster. It's on by default at Faster, and off at Standard and More secure.
- No longer mistakes your head for a photo edge.

**Mac Stats**

- Much lighter: the CPU page uses about 25% of a core (was about 50%), the overview about 30% (was 50%), and an idle open panel about 4% (was 25-30%) thanks to a calm mode when the pointer is still.
- Fixed "CPU 0.0 W" in the Power tile, and the tile no longer bounces between two heights.
- "100%" stays on one line in the CPU tile.

**Fixes and polish**

- The screen no longer stays dim after you open the lid.
- Swipes for skip and Shazam need more travel to complete.
- No more generic "exec" icon on notifications, such as iPhone ones from Apple Card.
- Smoother bubble on Macs without a notch.
- Glass look and Extended brightness moved to the General settings page, and the Glass look wording now says the battery and Mac Stats panels follow it.

## 1.7 (2026-11-24)

### Extended brightness

- **Brighter than 100 on an XDR MacBook Pro.** At 100, hold the brightness-up key for a second and the whole screen goes past it, up to 160, using the display's HDR headroom. A red bar fills over the white one from the left to show how far, and the number counts on past 100. Brightness-down takes the extra off first, then the white bar as usual.
- **It shows you how.** Reaching 100, the bar bumps against its end and then suggests holding the key for XDR brightness. Holding fills the bar with red and the sun swells until it unlocks with a flash.
- **The Display page knows.** The brightness slider in Controls and on the Display page shows the extra in red with an XDR label, and the Display page says it uses more battery and heat, with a Turn Off button.
- It turns itself off when the screen sleeps or locks, the lid closes, below 20% battery, or when the Mac runs hot, and never stays on after a restart. Settings > Notch > Extended brightness turns it off.

### Mac Stats

- **Your Mac's vitals in the menu bar.** Turn on Settings > Mac Stats (or Mac Stats in the features list) for one compact menu bar item beside the battery: the CPU temperature over what the whole Mac is drawing, the fan speed, then bars for the CPU (one bar, its halves the efficiency cores in green and the performance cores in blue), the GPU (purple) and memory (cyan).
- **Warnings you can't miss.** A bar turns yellow above 70% and red above 90% once it has stayed there a few seconds, and memory by memory pressure rather than by how full it is. The temperature turns yellow from 80 °C and red from 95 °C.
- **Click for the details.** A panel like the battery stats: CPU, GPU, memory and power at a glance, temperatures and fans. Click a part for its page: the last 10 minutes, each core, the memory breakdown, and the apps using the most.
- **Names you can read.** The app lists add helpers up under their app (Claude, not "Claude Helper (Renderer)"), with its icon, and give macOS's own processes a plain name, with the real one underneath: "Drawing the screen" (WindowServer), "Spotlight indexing", "Sound".
- **Control the fans.** Turn on "Let me control the fans", install the small fan helper once, and the Fans page gets Automatic, Manual (one slider for both fans) and Full Speed. The fans always go back to Automatic when Dynamic Peninsula quits, the Mac sleeps or restarts, or the CPU gets too hot.
- **Every part can be switched off** on its own in Settings > Mac Stats, with how often it updates and whether it uses colour.
- **Quit what's using the most.** On the CPU and Memory pages, hover a row and click ⓧ to quit it. If it won't quit, the row offers Force Quit.
- **It all moves smoothly.** The panel fades in as it drops into place. Numbers roll up or down to each new reading, bars ease, and every graph glides to each reading and slides along as time passes. Pages fade in as the panel settles to their size, the app lists stay put unless one app clearly passes another, and tiles and buttons respond to the pointer. Reduce Motion keeps it still.

### Fixes

- **Much less CPU while idle.** Once the battery stats had been opened, their power-flow animation kept redrawing out of sight, keeping Dynamic Peninsula near 20% CPU. The menu bar panels now let go of their contents when they close.
- **The menu bar stays still.** The Mac Stats item keeps the same width as its numbers change, so the icons beside it no longer shift.
- **Switching fan modes quickly works.** The newest choice wins. Automatic can call off a takeover that's still starting, and a fan the system was still handing back is taken over again.
- **Clicks reach the top of the screen on Macs without a notch.** With "Bubble from the top edge" on, hovering the top strip (a full-screen browser's tab bar, say) used to block clicks across 260 pt, so a tab's close button didn't work. Now only the small pill itself takes clicks and the two-finger swipe down; the rest of the strip stays clickable.
- **Typing a Wi-Fi password no longer opens search.** The first letter typed into the password (or username) box used to start a search over the Wi-Fi page; text fields now keep their own typing.

## 1.6.1 (2026-11-24)

- **The new battery look.** The battery in the menu bar, on the battery page, in quick info and in the charging animation now matches Apple's 2027 design: no outline, just a pale battery that the charge fills from the left.
- **Energy Mode in the battery stats.** The menu bar battery's stats now have the Low Power / Automatic / High Power switch from the notch's battery page, for the power source you're on.

## 1.6 (2026-11-24)

### Shazam in the notch

- **Name the song playing around you.** Press the new Shazam button in the controls, next to the battery, or pull Shazam in with two fingers sideways over the notch while nothing is showing.
- **Pulling it in feels physical.** The Shazam mark follows your fingers in from the side and pulls back against them, and a ring around it fills as you go. When you've pulled far enough, the ring closes and the trackpad clicks. Let go there and the mark lands with a small bounce and starts listening. Let go too soon and it springs back out, and nothing happens.
- **While it listens,** the mark pulses with ripples running out of it and a small equaliser dances on the other side. To stop it, drag up or down with two fingers: it follows your fingers and stops once you've dragged far enough, or click it.
- **When it finds the song,** the notch grows into a card. The mark flies into the cover's place, the cover lands on it, and the title and artist slide in.
  - Click the card to open the song in Apple Music.
  - Use the copy button for "Title – Artist", or hover the title or the artist and click to copy just that.
- **Saved to your Shazam history.** Songs it finds are added to your Shazam library, so they also show up in Shazam on your iPhone.
- **Microphone and network.** It asks for the microphone the first time and uses it only while listening. Only a short sound signature is sent to Shazam, never the recording. Because it listens through the microphone, it can't hear music playing through your headphones.
- **Turning it off:** Settings > Features > Shazam.

### Face Unlock

- **One Security choice:** Faster, Standard or More secure, instead of several modes and switches. Each tries the quietest check first: a model that tells a real face from a photo or screen, which unlocks you straight away when it's sure.
  - When it isn't sure, Standard briefly lights the screen.
  - More secure lights the screen more readily, and as a last resort asks for a random blink, smile or head turn.
  - Faster never lights the screen and asks for a blink instead.
  - Your old choice carries over to the nearest level.
- **The light check no longer depends on your wallpaper.** The screen glows white under the notch for about two seconds, so the scan stays visible. The glow's strength follows the room's light: soft in a dim room, using the XDR display's extra brightness in a bright one, and none when the room is too bright for it to matter.
- **The Match threshold slider is gone.** The Security level sets how closely your face has to match. Once it has learned from 20 unlocks, it tightens to just under your usual scores, up to 0.55 on Faster, 0.60 on Standard (as in 1.5) and 0.75 on More secure.
- **One learning switch.** "Learn from successful unlocks" and "Raise the threshold as it learns my face" are now one switch, "Learn my face from unlocks". The spoof model and lighting the screen in a dark room are always on.
- **Test recognition** shows the threshold in use, and what the scan would do with the spoof model's current score ("Unsure: would glow", "Fake: would doubt").
- **A real face the spoof model doubts can still unlock.** The model can take a real face for a photo, a hood round your face especially. On Standard and More secure that face is no longer refused straight away: the screen glows to check its shape and then you blink (or do the random challenge), both. If the glow doesn't vouch, it's refused as before; a photo or a screen doesn't answer the glow. In a room too bright for the glow, the model's "fake" no longer refuses at all and the blink is asked as soon as your face matches, as it already was with direct sun on your face. Faster still refuses it. The model also has to be sure for about 0.7 s before it refuses, not 0.2 s, so a face it wavers on isn't refused on every attempt.
- **The lock screen says what it's doing.** Instead of "Checking": "Recognizing you", "Making sure it's you", "Hold still: checking with light" during the glow, and in the sun or a very bright room "Bright environment detected, blink to unlock", asked as soon as your face matches instead of after trying the glow.
- **Simpler face setup, and a new look.** Instead of moving your head in a full circle: look straight ahead, then tilt your head up, down, left and right as the notch asks. A line-drawn face, like Face ID's, replaces the grid of dots: during setup it sits in a ring whose next quarter glows (brighter once you've turned far enough) and fills in when done; on the lock screen it breathes while looking, blinks when it wants a blink, and turns into a check when you're in. Your face is scanned the same way as before (the model looks at one photo at a time), just from 4 directions instead of 8, with 3 photos each.
- **Scan Again saves your new scan.** Re-enrolling (to add glasses, say) failed just as the circle closed with "Couldn't get a clear scan. Try better light": the light was fine, the new scan couldn't replace the old one in the Keychain. It's now updated in place, and if saving ever fails it says so. Learned looks are saved the same way.

### Notifications and Messages

- **Longer notifications.** They grow downward to fit their text, up to 6 lines in the bar and 10 on the hover card, so most can be read without hovering.
- **Messages in the notch is now a window onto Messages.** Conversations show read only, smoothly and live as messages arrive; one big Reply in Messages button opens the conversation there to answer. Replying, tapbacks and the emoji picker in the notch are gone, so Messages no longer has to come forward and nothing stutters. The back button always goes to the conversation list, and a notification's Reply button is now View. Dynamic Peninsula no longer asks to control Messages.
- **Contact photos in Messages.** The inbox and a conversation's header show the person's photo from Contacts, where they have one. Group chats keep their initial.
- **Connecting AirPods is left to macOS.** The notch no longer shows its own "Connected" when AirPods or another Bluetooth device connect: macOS already shows its card in the top-right corner, and it can't be moved away, so the notch only repeated it. Wi-Fi and Focus still show in the notch, and connecting a device from the panel works as before.

### The panel

- **Settings from behind the camera.** With the panel beside the notch, move the pointer behind the camera: the header fades and "Click to open Settings" appears across it. Click to open Settings. The gear is gone from there, and Shazam moved to the right side, so the battery no longer gets cut off.

### Wi-Fi and Bluetooth

- **Says when Location is the problem.** Without Location access macOS hides the network's name, and the notch used to say "Not connected" even though you were. It now says "Location needed" in quick info and on the Wi-Fi tile, and "Connected · name needs Location" in Wi-Fi's details, where the button to allow it is.
- **Your devices' own names.** AirPods and other devices show the name you gave them ("Marco's AirPods Pro"), as Bluetooth Settings does, instead of just the model.
- **Battery for AirPods and other devices.** Bluetooth's details show each connected device's charge: the earbuds and the case for AirPods, one battery for others. Quick info shows it next to the device's name. 20% and under is red.

### Fixes

- **No dark lines around the notch.** With the glass look, the closed notch no longer has dark lines around it.
- **Setup fits the screen.** The setup window can be resized, is never taller than the screen, and its feature list scrolls, so Continue is always in reach (with a larger text size the list ran past the bottom).
- **Shazam is steadier.** Stopping Shazam just as it found a song could crash Dynamic Peninsula; it no longer does. A slow network no longer holds the song back waiting for its cover. Locking the Mac or pausing Dynamic Peninsula stops Shazam, so the microphone isn't left listening behind the lock screen.
- **Messages keeps up.** The unread count no longer stops updating if Messages' history log was missing when Dynamic Peninsula started.
- **Conversations open without a hitch.** A conversation is read in the background before the panel switches to it, so the island keeps moving smoothly, even while the inbox is refreshing.
- **An unusual message can't crash it.** Message text is read by Dynamic Peninsula itself instead of by an old system decoder that crashed on anything it couldn't read.
- **No more log file.** The AirPods diagnostics file the test builds kept in Library/Logs is gone, and removed if it's there.
- **Battery stats icon click.** Clicking the menu bar battery while its stats are open now closes them instead of opening them again. Clicking elsewhere to close them, then clicking the icon, no longer opens them straight back up.

## 1.5 (2026-11-23)

### Islet is now Dynamic Peninsula

- It's not quite an island: it's joined to the top of the screen. The app, its menus, Settings and the release are now called Dynamic Peninsula. It's the same app underneath, so your permissions, Face Unlock, settings and updates carry on as they were.
- A new icon to match: a black peninsula as wide as the real notch, joined to the top edge of the screen, with a beach, shallows and surf, in a turquoise sea.
- Updating from 1.4 installs it as Islet.app; the update after that renames it to Dynamic Peninsula.app.

### Menu bar battery

- The menu bar icon can be a battery instead of the pill, so it can stand in for the macOS battery icon and not take up a second spot. Turn on "Battery in the menu bar" in Settings > Battery (or in the features list); Settings has a shortcut to Control Center settings, where you hide the macOS one.
- It draws like macOS's: the charge as a fill, a bolt while charging, a plug when plugged in and not charging, red at 10% and yellow in Low Power Mode, with the percentage beside it (can be turned off). The fill turns green while the battery is actually charging, so you can tell at a glance when a plugged-in Mac isn't.
- Click it for battery stats: time left or to full, time since unplugged, power source, cycle count, temperature, battery health, a chart of the last 12 hours, and a live diagram of where the power is flowing: from the battery, the charger or both into the Mac, and from the charger into the battery while it charges. The lines thicken and flow faster with more power. Or set the click to open the control center, as from the notch. Right-click still gives the app's menu.
- With a charge limit set, the stats say "Time to 85%" (timed to the limit, not to full) with the limit right under it.
- With the glass look on (macOS 26 and later), the stats are Liquid Glass like Control Center's, following System Settings' Liquid Glass and Reduce Transparency choices, with text that stays readable on light or dark glass.
- The chart starts full: the hours before the app was running come from macOS's power log. A day of charge history is kept on the Mac (Application Support/Islet); nothing leaves it.
- Live figures: the stats and the battery page update every second from the Mac's own power sensors (the battery's figures only change every 30 seconds or so), and the charger, Mac and battery numbers always add up.
- Charging shows at once: when a charger goes in or out, and when more power comes in than the Mac is using, it shows as charging even before the battery's own flag catches up (which could take a while and showed "Not Charging" with 50 W going in).
- Every battery in the app (the menu bar, quick info, the battery page and the charging animation) now has the same shape: a body twice as long as it is tall.

### Messages

- A messages pill shows next to the battery in the panel when you have unread messages, with the same count as Messages' badge: chats with unread messages from known senders. It reads Messages' own history, so reading on your iPhone clears it too, and replying from the notch clears that chat.
- Click it for an inbox: chats with new messages first, then your other recent ones. A conversation opened from it has a back button to the inbox.
- Photos and stickers show in conversations instead of "Attachment", including stickers placed on a message. Click a photo to open it.
- The Emoji & Symbols picker (⌃⌘Space or the smiley button) now opens in front of the panel instead of behind it.
- With the panel open, swiping up closes it only from the notch itself, so scrolling the inbox or a conversation doesn't close the panel.

### Volume and brightness

- Turning the volume or brightness while the unlock animation is playing (or on the lock screen, or during the face scan) now shows it: the island grows a row underneath with the level, instead of the change going unseen until the animation finished. When the unlock finishes first, the level's icon, bar and number glide up into the level's own place.

### Face unlock

- Face unlock now only uses the MacBook's own camera. An iPhone (Continuity Camera), a USB webcam or a virtual camera could be fed prepared video, so they're never used.
- New "Automatic" liveness check, now the default: once your face matches, the screen brightness swells gently once and comes back. A real face lights up by its shape (the face more than the room behind it, the middle of your face more than its sides); a photo or a phone screen doesn't. When that and the new spoof model agree, it unlocks with nothing to do. Otherwise (a bright room, say) it asks for a blink, smile or head turn as before.
- A spoof model (Minivision's MiniFASNet, runs on the Mac) refuses faces it's sure are a print or a screen, in every mode. Settings > Face Unlock can turn it off.
- It learns how your own face responds to the light, and after 8 unlocks a different face shape isn't vouched for.
- Optional: "Raise the threshold as it learns my face". After 20 unlocks the match threshold moves up to just under your usual scores (at most 0.15 above the slider). Only your own confirmed unlocks move it.
- Test recognition shows the spoof model's verdict, and Check Light runs the brightness check and shows what it measured.
- In direct sun, Automatic skips the brightness swell and asks for the blink (or smile, or turn) straight away: it spots sun on your face from one side being much brighter than the other, or blown-out skin. The spoof model doesn't refuse your face in that light either; the challenge decides. Test recognition shows when it sees harsh light.
- Settings > Face Unlock > "When a challenge is needed, just ask me to blink" (under Automatic): the fallback is always a blink instead of a random blink, smile or head turn. Off by default.
- The light check works in more rooms: it reads the room from spots all around your head instead of two corners, and when none is readable (bright lights or windows behind you) it compares the middle of your face with its sides instead of giving up. Before, a blown-out corner meant it always asked for a blink, even with the spoof model sure you were real.
- The light check is quicker: it decides as soon as the swell peaks instead of waiting for the screen to come back, and once it gets no response in a scan, the next tries go straight to the challenge.

### Fixes

- The app no longer freezes at launch while macOS's Bluetooth permission prompt is waiting for an answer: it asks in the background and starts Bluetooth once you've answered.
- Macs without a notch: the island now answers the pointer at the top of the screen while you're on the desktop. macOS doesn't send pointer moves to other apps while the desktop is in front, so the app now also watches them another way.
- Search opens with ⌥Space by default, so it doesn't take ⌘Space from Spotlight. You can still give it ⌘Space in Settings > Search.
- Contacts permission: pressing Allow now asks for access. Before, the app was missing the Contacts entitlement its signing needs, so macOS refused silently and System Settings showed an empty Contacts list.
- Settings' sidebar shows the version on its own line under the name.
- After turning on a permission like Full Disk Access, System Settings' "Quit & Reopen" now brings the app back. It used to quit and stay closed.

## 1.4 (2026-11-22)

### Notifications

- Banners show under the notch instead of the top-right corner, and still go to Notification Center. The title and message sit in a wide bar under the wings, or in the chin when the menus are wide.
- Hover for the full card, click to open it, swipe up to dismiss.
- When several arrive at once, they stack: the next one tucks underneath, then the notch shows "2 more", "3 more".
- Opening the panel always shows the controls (or music). Waiting notifications ride along as a pill at the top. Click it for the full list, with Clear all and a back button.
- The banner's own buttons come along, such as approving a Duo sign-in from the card or the list (never from the small bar).
- iPhone notifications get an iPhone icon, and time-sensitive ones say so in orange.

### Messages

- Click a message (or Reply) and the conversation opens under the notch, with contact names and a reply field that sends through Messages.
- New messages appear as they arrive.
- Read receipts: your last message says "Read 2:31 PM" once they've seen it (when they share read receipts).
- Right-click a message to react with a tapback, or "Other Emoji in Messages…" for any emoji. Reactions show on the bubbles.
- Emoji in replies: the smiley button or ⌃⌘Space opens Emoji & Symbols. Type a word like "smile" first to search for it.
- Two fingers scroll lists in the panel (conversations, notifications, Wi-Fi, Bluetooth). Swiping up only closes the panel once the list can't scroll further.

### Music

- Music leaves the notch while its app is in front, and comes back when you switch away.
- When you've swiped music away, hovering the notch shows the album's colours instead of the old green dot.
- Hovering music in the wings turns them into a wide bar with the song's name.
- Swipe left or right with two fingers to change songs. It follows your fingers, the trackpad taps halfway, and it slides back if you don't go far enough.

### Charging

- Plugging in, the percentage rolls up from empty as a battery fills beside it, and the bolt springs in on top just as it lands. Low battery rolls down and drains in red.

### Search from the notch (⌘Space)

- It finds:
  - apps, with the 7 you used last waiting under an empty field;
  - files, Shortcuts and System Settings pages;
  - answers to sums;
  - Spotlight and web searches, in the last two rows.
- Keys: arrows move, Return opens, ⌘Return shows it in Finder, Tab completes, Esc clears and then closes.
- Typing works straight away: letters show while it opens. Typing in the open panel starts a search too.
- Contacts:
  - Return opens the person in Contacts.
  - Message, Call, FaceTime and Email buttons sit on the right.
  - "call mom", "text mom", "facetime mom" and "email mom" do that on Return. A text opens the conversation in the notch.
- Settings warns when Spotlight still has the shortcut. You can pick another shortcut, turn it off, or choose the web search engine.

### Settings redesign

- Pages in a sidebar, with Islet's status on top: "Everything is set up", or "N things need attention" with the fix for each.
- Permissions fold into one line while they're all allowed. One that's off shows on the pages it breaks, with a badge in the sidebar.
- Face Unlock has its own page.
- Islet checks permissions again whenever the window comes to the front.

### The panel

- When the menu bar has room, the panel opens flush with the top of the screen, growing straight out of the notch with
  its header beside the camera. With menus or icons in the way, it hangs under the notch as before.

### Pick your features

- Setup starts by asking what you want Islet to do: volume and brightness, notifications, Messages, Focus, search and
  Face Unlock. It then asks only for the permissions those need, each listed once with what it's for.
- Settings' Islet page lists every feature with a switch and how it's doing ("Ready", "Needs Full Disk Access").
  Turn one off and Islet stops asking for what only it needs. Permissions are grouped into what your features use
  and what they don't.
- Search's shortcut is a plain choice: take over ⌘Space (Spotlight moves) or keep ⌘Space for Spotlight and use
  another one for Islet. Settings and setup show what's true right now and tick themselves off once Spotlight moves.

### Quick info

- Move the pointer over the notch while nothing is showing to see the time and date, the battery, and your Wi-Fi network
  and Bluetooth device. Click and they glide into their places in the panel as it opens. Turn it off in Settings >
  Notch.

### Ask Siri

- Type "siri" and a question in search, or just a question, and press Return: Islet opens Spotlight with it asked,
  and Siri answers there. When search finds nothing, Ask Siri comes first too. (macOS 27; turn it off in Settings >
  Search.)

### Fixes

- Plugging in the charger shows the charging animation straight away. Before, it waited a couple of seconds for macOS to
  work out the time to full; that now fills in once it's known.
- Clicking a notification in the panel's list now opens it in place, with its whole message and its buttons (Open, Reply, or the app's own). Before, it opened the app behind the panel and left the list showing.
- Without a notch, the chevron no longer drops down over Mission Control when the pointer reaches the top of the
  screen, so the windows and Spaces up there can be clicked.
- Swiping music away while hovering the notch: the song's name now fades as the notch pulls in, instead of showing on
  the desktop under it (and sometimes staying there).


## 1.3 (2026-11-20)

- Glass look: like Siri's island on the iPhone, the island stays black and a strip along its bottom edge fades into
  glass, the desktop showing through blurred, with a light rim and a soft coloured glow. The panel's tiles and buttons
  are glass too. Turn it off in Settings → General → "Glass look".
- Battery page: click the battery in the panel's header for the charge and what it's doing, maximum capacity, cycle
  count, the charger's wattage or how much power the Mac is drawing, and the time to full or left, kept live while the
  page is open. With a charge limit set in Battery settings, it shows the limit (click it to change it there), times
  charging to the limit, and says when it's holding there.
- Energy Mode on the battery page: switch between Low Power, Automatic and High Power for the power source you're on.
  The first switch asks for your admin password once; after that it's instant (Settings → General can take that
  permission away again).
- The panel closes when one of its Settings… buttons opens System Settings, so the window isn't left under it.
- Cleaner Wi-Fi, Bluetooth, Screen Mirroring and Sound pages: no grey box, the page sits straight on the island, with
  Control Center style rows that light up under the pointer and the one in use on a glass pill.
- The notch answers the pointer whatever it is showing: hover over the wings, the wide bar or the chin and it swells a
  little with a springy bubble, then settles back when you move away. It reacts straight away, even in the middle of
  an animation (wings springing out, the chin dropping), instead of waiting for it to finish. What it shows grows
  with it, so the spacing stays even.

## 1.2.3 (2026-11-19)

- Islet checks for updates on its own: about a minute after it opens, then every 6 hours (and again after the Mac
  wakes if that long has passed). When a new version is out, a blue **Update** pill appears next to the battery in
  the panel; click it and the update plays out in the notch, progress bar, restart and all. It never installs
  without that click. Turn it off in Settings → Updates → "Check for updates automatically".

## 1.2.2 (2026-11-19)

- Updates no longer need the GitHub CLI or a GitHub account: Settings → Updates reads the latest release straight from
  GitHub and downloads it. It still runs only when you click Check for updates, and installs the update only if it is
  signed by the same developer as the copy you have.
- Updating plays out in the notch without a break, with one progress bar for the whole job: downloading (with the
  real percentage), verifying, installing and restarting. When it's done the bar turns green and draws itself into a
  check. The island stays on screen through the restart. The new version is put in
  place and opened while the old one is still showing "Restarting Islet…"; it takes over the island in the same
  shape, the old one quits, and the island carries straight on into "Updated to …" with a What's new button (click
  it for the release notes in their own window). The wide bar is used when the menu bar has room, the chin
  otherwise. If the new version doesn't start, the old one is put back and keeps running. Settings → Updates also
  has a Release notes button before you install.
- The chin (the bar under the notch used when the menu bar has no room) has the same 16 pt rounding on all four
  corners, instead of tighter corners at the top.

## 1.2.1 (2026-11-19)

- Macs without a notch: the drop that hangs from the top edge when you hover under the camera is now shaped like the
  notch, square at the top and flaring into the edge with rounded corners only at the bottom, instead of a pill that
  didn't quite meet the bezel.
- Keyboard brightness: the Display page of the panel has a keyboard backlight slider under the screen's
  (on Macs with a backlit keyboard), and the keyboard backlight keys, on Macs that have them, show the level in the
  island like screen brightness instead of the system's display.
- Focus: the icon next to the battery chip and the "on" notice now use the Focus's own colour and symbol from System
  Settings (orange for School, and so on), not always purple. A Focus turned on by its schedule now shows too; before,
  only one turned on by hand did. When two are on, the most recent one shows.

## 1.2 (2026-11-19)

**Macs without a notch**
- Islet now runs on MacBooks without a notch, and with the lid closed on an external display. Setup has a new step,
  **Your Mac**, which also lives in Settings → General. It asks whether this Mac has a notch (it starts on what macOS
  reports) and what to do without one:
  - **Bubble from the top edge** (the default): notices drip out of the top edge under the camera like a drop of
    liquid, come loose and float just below the menu bar, then rise back into the edge. Volume, brightness, charging,
    connection notices, Wi-Fi join progress, the face scan and the unlock animation all show this way. Music and the
    lock-screen padlock don't stay on screen, since a floating card can't sit there all the time.
    - Hover the middle of the menu bar, under the camera: a drop hangs down from the edge with an arrow at its tip.
      Swipe down with two fingers (or click it) and it lets go and bubbles out into the panel, music player included.
      Swipe up, click away or press Esc to close it.
  - **Drop down from the menu bar icon**: click Islet's menu bar icon and the panel drops down under it; right-click
    (or Control-click) for the menu. Notices grow out of the menu bar under the icon.
  - **Off**: no island at all, for using Islet just for face unlock.
- Choosing "No notch" on a notched Mac uses the no-notch style there too.
- Without an island in the notch or at the top edge, the menu bar icon always shows, since it's the way to Settings.

**Face unlock**
- New "Prove it's live" setting: **Random** (the default) asks for a blink, a smile, or a head turn left or right,
  picked at random for each attempt, once your face matches. The scan says which ("Smile to unlock", "Turn your head
  left"...) and gives 8 s to do it; a recorded video is unlikely to do the right thing in time. **Blink** keeps the
  old behaviour, **Off** matches the face only. Turning blink off before carries over as Off.
- Settings → Test recognition ticks Blink, Smile, Left and Right as each is seen, to check they work on your face.

**Wi-Fi**
- Networks that sign in with a username and password (WPA/WPA2/WPA3 Enterprise, as at work or university) now ask for
  both, marked with a person-and-key icon instead of a padlock.
- The connected network is always at the top of the list, with a **Disconnect** button. (Turning auto-join on or
  off for a network isn't possible: macOS only lets its own apps change that, so use Wi-Fi Settings.)
- Saved networks join straight away with what macOS stored, asking for the password only if that fails.
- Phones offering Instant Hotspot (your iPhone, or family members') are listed even when they aren't broadcasting,
  like Wi-Fi Settings' "Personal Hotspots": hotspot icon, cellular bars and a battery icon (phones only report
  their battery in quarters, so there's no percentage). Tap one and the phone turns its
  hotspot on, hands over the network's password, and the Mac joins it.
- A phone's Personal Hotspot is shown as one: the tile says "Hotspot" with the hotspot icon, the detail says
  "Personal Hotspot · <name>" and tags the network in green. Hotspots in the network list get the hotspot icon
  instead of the Wi-Fi one.
- Joining a Personal Hotspot (including when the Mac does it by itself) shows in the notch like volume does: the
  wide bar with the hotspot icon and cellular bars, and the phone's name under it (the chin when the menu bar is full).
- Joining a network or hotspot from the panel shows live progress if you close the panel before it finishes: the
  wide bar (or the chin) with the network's icon breathing and a spinner, the step underneath ("Asking Marco's
  iPhone…", "Joining…"), then a green check and "Connected to …", or a red cross and what went wrong.
- Connection notices (Wi-Fi, hotspot, Bluetooth, Focus) are passive: they don't show while the panel is open or in
  the few seconds after it closes, and joining a network from the panel never shows one.

**Notch motion**
- The wings (charging, media, events) close more smoothly: they pull in to a pill just bigger than the notch and
  ease down into it, like the chin does, and the icon and text draw in toward the notch as they fade instead of
  vanishing while the shape is still moving.

**Controls**
- After opening a tile's detail and going back, the tile kept its icon and text but lost its grey card. Fixed.

## 1.1.3 (2026-11-19)

**Face unlock**
- Locking with the power button (or Ctrl-Cmd-Q, or Apple menu → Lock Screen) no longer unlocks straight back. The
  scan waits for **Command+Shift**: the island shows "⌘⇧" beside the padlock and now and then spells out "Press ⌘ + ⇧
  to use Face Unlock". Opening the lid, or waking the display after it went to sleep, still scans by itself.
- Command+Shift also starts a fresh scan after one gave up, any time the Mac is locked.
- With no face in front of the camera for 10 s, the scan says "No face in view" and stops, instead of looking for a
  full minute.
- After the screen saver, the scan starts once it is dismissed, not while it is still showing.

## 1.1.2 (2026-11-19)

**Notch motion**
- Closing works like the iPhone's island: the chin or the expanded panel folds into a pill a little bigger than the
  notch, its corners staying round the whole way, then the pill eases down into the notch.
- Hovering over the notch while the chin grows out of it or folds back in no longer restarts the motion halfway: the
  shape keeps going, and a part that is already moving turns toward its new size with its momentum instead of pausing.

**Wide bar vs chin**
- With Islet's own Settings (or setup) in front, the menu bar check always failed and fell back to the chin. It now
  measures Islet's menus directly, so the wide bar is used whenever there is room, the same as in any other app.

## 1.1.1 (2026-11-19)

**Face unlock**
- Photo protection: a face has to blink before it unlocks (Settings, on by default), and a face inside the edge of a
  held-up photo, phone or tablet is refused. The scan shows "Blink to unlock" while it waits.
- Learns from successful unlocks: a live unlock that matched your original scan well is kept as an extra look (up to 24),
  so new light, glasses or a haircut are recognized. "Forget learned looks" is in Settings; scanning again resets them.
- In a dark room the screen eases brighter to light your face during the scan, then eases back.
- Test recognition shows whether a blink was seen, a photo edge, and the light level.

**Volume and brightness**
- The bar glides between levels on a spring, and the number rolls up or down. The Control Center sliders and their
  percentages animate the same way when you press the keys.

## 1.1 (2026-11-19)

**Control Center in the notch**
- The expanded notch is now a Control Center page: Wi-Fi, Bluetooth, AirDrop and Screen Mirroring tiles, a battery chip,
  a read-only Focus icon, and condensed brightness and volume sliders.
- Tap a tile's round icon to switch it, or the rest of the tile to open it. Wi-Fi lists and joins networks (secured ones
  ask for the password), Bluetooth lists the headphones, speakers, keyboards, mice and controllers you connect on purpose,
  Mirroring lists nearby iPads for Sidecar, AirDrop shows its mode and opens Finder's AirDrop window.
- Tap a slider to open its page: Display (brightness, Dark Mode, Night Shift, True Tone) and Sound (volume, output devices).
- Pages glide: sliders, tiles and the media name and artwork move to their new place on a spring, and the notch bubbles to
  its new size (Wi-Fi and Bluetooth get a taller panel).
- The Now Playing page matches the rest and has a back arrow to the controls.

**New island animations**
- Focus on and off, Wi-Fi connected and a Bluetooth accessory connected animate like charging: a wide notch when the menu
  bar has room, the chin otherwise.
- Volume and brightness use the wide notch (icon, number, 16-step bar below) when it fits. Option + Shift with the keys
  adjusts in quarter steps.
- The right side of the media wing shows the playing app's icon instead of the level bars.

**App**
- New app icon and a first-run setup: permissions (Accessibility, Camera, Location, Full Disk Access), optional face
  unlock, and a tip to hide the system Control Center icon. "Run setup again" is in Settings.
- Settings gear in the expanded notch; the menu bar icon can be hidden (Settings). Fixed a crash when hiding it.
- Settings > Updates checks the latest GitHub release (needs the GitHub CLI) and installs it.
- The lock stays put when the face scan starts, and the lock-screen bar has equal padding around the lock and check.

**Known gaps**
- System banners for Bluetooth and Focus are not hidden; turn them off in System Settings if you want only the island.
- Joining a secured Wi-Fi network with a password, connecting a Sidecar iPad, and the AirPlay display list are untested or
  unavailable. TVs and AirPlay displays open Display Settings.
- Full Disk Access is needed to see the active Focus; restart Islet after allowing it.

## 1.0 (2026-11-18)

First release: the notch as a dynamic island with now playing, charging and battery events, volume and brightness HUD
(16 steps), face unlock for the lock screen with the face-enrolment and scan animations, the unlock animation, and a DMG
installer.
