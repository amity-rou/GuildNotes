# GuildNotes 1.3.0-beta

GuildNotes lets guildmates share notes about map locations, NPCs, players, items and general topics in WoW Forever (client 1.60.1). Each participant needs the add-on; sharing requires a guild.

**Work in progress:** this is an early beta. Features and compatibility may change, and in-game testing with multiple guild members is still needed.

GuildNotes was made using generative AI. The project icon was also generated using AI.

## Install
Copy the `GuildNotes` folder into `World of Warcraft\_forever_\Interface\AddOns\`, then restart the game. After updating an existing installation, use `/reload` or restart the game.

## Use
- `/gn` opens the notes window, `/gn config` opens settings.
- Hold **Ctrl** and click the world map or minimap to drop a pin (rebindable in Settings > Controls).
- Hold **Alt** and click an item (bags, chat) to note it.
- Right-click a player or unit frame and choose **Add Guild Note**.
- Key bindings: Game Menu > Key Bindings > AddOns > Guild Notes.
- A glowing note badge marks noted NPCs/players (above their nameplate and next to your target frame) and noted items in your bags. Toggle it under Settings > Alerts > Note badges.
- Toasts pop up when you walk near a pin, meet a noted NPC/player (nameplate range, target or mouseover) or loot a noted item. `/gn toast` previews one.
- Other commands: `/gn new`, `/gn target <text>`, `/gn here <text>`, `/gn item [link] <text>`, `/gn say <text>`, `/gn minimap`.

## Rules
- Notes are plain text, up to 90 characters. The add-on sends notes and version information to other add-on users over the guild addon-message channel.
- Notes are stored by the guild's club ID. When that ID is unavailable, the add-on does not load or share notes. Outgoing and incoming messages are checked against the current guild ID.
- Notes, authors, locations, deletion markers and settings are stored locally in the game's SavedVariables. Do not put private or sensitive information in notes.
- You can delete your own notes. Guild master and rank 1 can delete any note; incoming officer deletions depend on the receiver's guild roster.
- Each local guild store allows up to 2,000 entries, including deletion markers. If the store is full, new notes may be rejected; deleting a note does not immediately free a slot.

## Known limits
- Version 1.3.0-beta uses a new protocol and does not exchange notes or version notices with the earlier releases. Guildmates must update manually. Older name-keyed notes remain in SavedVariables but are not automatically imported, because their guild identity cannot be verified.
- Synchronization is not guaranteed: older missed notes, large backlogs and some deletions can be missed. Guildmates may see different notes.
- Addon messages are not authenticated by this add-on. A modified client can impersonate an author, forge relayed deletions or manually share notes elsewhere; officer controls are not a security boundary.
- NPC/player alerts need nameplates on, or targeting / mouseover.
- Minimap placement and proximity distances may be approximate. Some UI features depend on the client's available APIs.
- The in-game update notice compares versions with online guildmates, not with a website. It cannot download or install updates.

## Publishing
- CurseForge submission requires a project description, a distinct original 400 x 400 PNG avatar, a license selection, and a ZIP file. Select WoW Forever 1.60.1 if offered; do not claim compatibility with other clients without testing.
- The GitHub release workflow creates a ZIP containing the `GuildNotes` folder and marks prerelease tags and 0.x versions as prereleases. GitHub's "latest release" link excludes prereleases; share the specific prerelease page instead.
- Upload the tested ZIP as a CurseForge Beta while it remains a work in progress, and provide an accurate changelog. CurseForge requires at least one Release file before a project syncs to its app by default.
- Test the add-on in game with multiple guild members before publishing. Project and file approval are subject to CurseForge moderation. Do not include external file-download links in the CurseForge project description.
- Blizzard requires add-ons to be free, readable, free of in-game advertising and donation requests, and not harmful to other players or realm performance. Review the [UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534) and [CurseForge moderation policies](https://support.curseforge.com/en/support/solutions/articles/9000197279-project-and-modpack-moderation-policies).
