# The Room 3DS: how combat works

Written 2026-12-21, from the game's scripts updated for v24. Confidence tags: **[Certain]** read in the code or seen in a simulation; **[Likely]** strong inference; **[Guessing]** filling a gap. Nothing here was measured on the console.

## Read this first

- **[Certain, in simulation] v23: A now works in the wrestling match and on the bank boss button.** Before v23, only touch worked in wrestling. Not checked on the console.
- **[Certain] v24: a missed meter now does no damage**, so taunting first is harder than before for poor timing. In the Chris fight at 20% accuracy it drops from 99% to 52% wins (88% if you dodge half the hits).
- **[Certain] Taunt (or Glamour) before attacking is still the better move** in every turn-based fight.
- **[Certain] The Mark party fight cannot be failed.** Win or lose, the story goes on.

## The fights

| Fight | Type | You | Enemy | If you lose |
| --- | --- | --- | --- | --- |
| Chris (drug scene) | Turn-based | Johnny 7 HP + Mark 20 HP | Chris 9 HP | Try again (either of you at 0) |
| Mark (party) | Turn-based | Johnny 12 HP | Mark 9 HP | Story continues |
| Claudette dinosaur (new in the port) | Turn-based | Johnny 12 HP | 9 HP (12 before v23) | Try again |
| Wrestling Mark | Button mashing | - | Mark | Story continues |
| Bank boss | One button | - | Boss | Cannot lose |

## Turn-based fights

### Turns [Certain]

- **Mark party and dinosaur:** Johnny starts. Each side gets **1 action** per turn, then sides swap.
- **Chris:** your side gets **2 actions** per turn (one Johnny, one Mark, in random order). Chris gets 1. Your side starts.

### Your actions [Certain]

| Who | Action | Effect |
| --- | --- | --- |
| Johnny | Toss (bottle) | Attack, uses the timing meter |
| Johnny | Taunt | Stuns the enemy: the next hit is stronger |
| Mark (Chris fight) | Toss (football) | Attack, uses the timing meter |
| Mark (Chris fight) | Glamour | Same stun as Taunt |
| Both | Run | Never escapes. Chris fight: wastes one action. Mark and dinosaur: loses the turn. From v24 it also gives a 33% auto-dodge for the rest of the fight |

### Damage [Certain]

| Meter | Enemy stunned | Damage |
| --- | --- | --- |
| Miss | No | 0 (blocked) |
| Good | No | 1 |
| Miss | Yes | 0 (was 1 before v24) |
| Good | Yes | **3** |

A stun is used up by the next hit, and cleared when sides swap. It does not stack.

### The timing meter [Certain]

The meter loops once per second (60 frames). It is "good" in frames 15-20 and 45-50: **two windows of 0.1 s each**. Pressing at random hits 20% of the time.

### Taunt in the Mark and dinosaur fights [Certain]

- The first taunt of a turn gives Johnny **one extra action**, so he can taunt and then attack.
- **1 time in 3** the enemy resists: no stun, and the extra action is lost.
- A second taunt in the same turn gives nothing.
- In the Chris fight a taunt is never resisted and gives no extra action.

### Enemy behaviour [Certain]

| Enemy | Each turn |
| --- | --- |
| Chris | Shoots Johnny or Mark (50/50). 1 damage; can be dodged from v24 |
| Mark / dinosaur | 50%: Glamour (dinosaur: roar), then attack for **3**, with a warning line first (v24). 50%: plain attack for **1**. Never misses on its own |

So Mark and the dinosaur average **2 damage per turn**, and Johnny lasts about 6 turns.

## Dodging (v24) [Certain in simulation, not tried on the console]

- Press A or tap as the enemy hit shows. **3 damage becomes 1, and 1 becomes 0.**
- The window is 0.25 s before the hit to 0.4 s after. Only your **first press** of each enemy attack counts, so mashing fails.
- Works on your side only: Johnny, and Mark in the Chris fight.
- The bottom screen shows "A: dodge as the hit lands", then "Dodged!" or "Auto-dodge!".
- **Run:** Johnny says "I can't run... but now I can see it coming." and each later hit has a 33% auto-dodge. Your own press is checked first. It does not stack.
- **Warnings:** Mark says "Watch this, Johnny."; the dinosaur says "RAAAWR! I'm definitely hungry." (both are draft lines).

## Wrestling Mark [Certain]

- First to **30 points**. Each tap or press of A is 1 point.
- Mark gets 1 point every 0.25 s.
- Stop tapping for more than 0.67 s and Mark gets **60 points per second** until you tap again. If he is behind, he first jumps to your score.
- To win you need at least 4 taps per second, for up to 7.5 s. Ties on the same frame go to Johnny.
- With no input at all, Mark wins about 1.1 s after the match starts.
- Winning gives the medal **Pusher** and Johnny shoves Mark in the next scene.

## Bank boss [Certain]

A cutscene with one button. Pressing it finishes the boss, gives the medal **Payback** and returns you outside the bank in rage mode. On the 3DS: tap it or press A (from v23).

## Odds

200,000 simulated fights per cell, using a copy of the rules above. "Accuracy" is how often you stop the meter in the good zone. "Dodge 50%" means you dodge half the enemy hits; how often you will really dodge is **[Guessing]**.

### Knocking out Mark (party) or the dinosaur, taunting first

| Accuracy | Before v24 | v24, no dodge | v24, dodge 50% | v24, dodge 50% + Run first |
| --- | --- | --- | --- | --- |
| 0% | 0.3% | 0% | 0% | 0% |
| 20% | 16% | 5% | 15% | 20% |
| 50% | 47% | 36% | 67% | 73% |
| 80% | 74% | 73% | 93% | 95% |
| 100% | 89% | 89% | 98% | 99% |

Attacking without taunting is unchanged without dodges (3.5% at perfect accuracy).

### Chris

| Accuracy | Stun first, before v24 | Stun first, no dodge | Stun first, dodge 50% | Attack only, no dodge |
| --- | --- | --- | --- | --- |
| 0% | 96% | 0% | 0% | 0% |
| 20% | 99% | 52% | 88% | 13% |
| 50% | 99.98% | 98% | 99.9% | 90% |
| 80% | 100% | 100% | 100% | 100% |

### What this means

- **The meter matters now.** Before v24 a stunned enemy took damage even on a miss.
- **"Perfect Drug"** still needs a stun and a good hit in all of your first 3 turns.
- **"Best Friend"** is for knocking out Mark at the party. [Likely, from the code]

## Bugs and oddities

1 and 2 are fixed in v23, 3 is changed and 4 fixed in v24; the rest are listed only.

| # | What | Effect | Source | Confidence |
| --- | --- | --- | --- | --- |
| 1 | A did not count in wrestling (**fixed, v23**) | Could not be won with buttons | Port: A does not send the "mouse down" the match reads | Certain in simulation |
| 2 | A alone did not press the bank boss button (**fixed, v23**) | Needed a tap or R then A | Port | Certain in simulation |
| 3 | Chris's shot ignored blocking and stun (**can be dodged, v24**) | Always 1 damage | Original script | Certain |
| 4 | The damage number on Chris's shot reused an old value (**fixed, v24**) | May show a number other than 1 | Original script | Likely |
| 5 | A second taunt in one turn does nothing | A wasted action | Original script | Certain |
| 6 | Mark's HP in the Chris fight (20) is far more than Chris can remove | Mark effectively cannot fall | Original balance | Certain |

## Code map

| What | Where |
| --- | --- |
| Setup, turns, actions, damage, wrestling rules, fight exits | `story/rpg.lua` (`f_SetupRPG`, `f_RPGNextTurn`, `f_RPGSwitch`, `f_RPGDamage`, `f_RPGTaunt`, `f_Wrestle`) |
| Menu buttons and meter press | `scripts/clips.lua`: `B[4459]` to `B[4468]` |
| Meter windows | `scripts/clips.lua`: `F[648]` |
| Hit, block and damage amounts | `scripts/clips.lua`: `F[4160]` |
| Who acts after a swap | `scripts/clips.lua`: `F[4524]` |
| Chris's shot | `scripts/clips.lua`: `F[4449]` |
| Dinosaur fight | `engine/dinofight.lua` |
| v24 changes: miss = 0, dodge, warnings, Run | `engine/combat.lua`, hooks in `main.lua` |
| Bank boss | `story/bankfight.lua`, `story/bankrpg.lua`, `scripts/clips.lua`: `F[4582]`, `B[4545]` |
| A button handling | `main.lua` (`pressA`), `engine/ui.lua` |

## Ideas (not implemented)

| Idea | Effect |
| --- | --- |
| Run: 1 in 3 heals 4 HP, used when low | About +2 points; mostly flavour |
| Run: random event (heal, free hit or a funny line) | Not simulated |
