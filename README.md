# GuildNotes 1.2.0

Shared guild notes for WoW Forever (client 1.60.1). Everyone in your guild who has the add-on sees the same notes on the world map, NPCs, players, items and general topics.

## Install
Copy the `GuildNotes` folder into `World of Warcraft\_forever_\Interface\AddOns\`, then restart the game or `/reload`. Every guildmate needs the add-on to see your notes.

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
- Notes are plain text, up to 90 characters, shared only over the hidden guild addon channel.
- You can delete your own notes. Guild master and rank 1 can delete any note.
- Each guild stores at most 2,000 notes.

## Known limits
- Addon messages can't be signed, so a modified add-on could impersonate another author.
- NPC/player alerts need nameplates on, or targeting / mouseover.
- Members only sync notes newer than the latest one they have seen.
