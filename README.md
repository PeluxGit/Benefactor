# Benefactor

Buff the strangers around you with one click.

Benefactor lists nearby players outside your group who are missing one of your buffs. Click a name to buff them. It picks the right rank for their level, skips anyone who already has the buff, and keeps the list steady so the row you're about to click doesn't jump away.

Made for World of Warcraft: Forever.

## Buffs

- **Priest:** Power Word: Fortitude, Divine Spirit, Shadow Protection
- **Mage:** Arcane Intellect, Amplify Magic, Dampen Magic
- **Druid:** Mark of the Wild, Thorns
- **Paladin:** Blessings of Might, Wisdom, Kings, Light, Sanctuary and Salvation

## How it works

- **Left-click** a name for the main buff, **right-click** for a second one (Thorns, Shadow Protection), **middle-click** to hide that player for a few minutes.
- Buttons next to each name cast one specific buff, for the ones you'd rather choose yourself.
- Buffs that are about to run out can be refreshed.
- A key binding buffs the next player in the list.
- Optionally thanks strangers who buff you with a random emote.

Benefactor finds players through friendly nameplates. It never changes your nameplate settings: friendly nameplates set to show names only work fine.

## Looks

With EllesmereUI installed, Benefactor matches its look, has its own page in EllesmereUI's options, and can be moved in Unlock Mode. Without it, Benefactor has its own options window.

You can resize the icons and names, color rows by class like a damage meter, and add a background and borders. Show Test Rows fills the list with sample players while you set it up.

## Commands

| Command | What it does |
| --- | --- |
| `/bnf` | Open the options |
| `/bnf test` | Show or hide test rows |
| `/bnf unlock` | Move the list (without EllesmereUI) |
| `/bnf help` | List every command |

## Credits

Buff, rank and range logic adapted from [Passerby Buffs](https://www.curseforge.com/wow/addons/passerby-buffs) by BloodnGrit (MIT, see `LICENSE-PasserbyBuffs.txt`).
