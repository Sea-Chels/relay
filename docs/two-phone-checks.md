# Checks that need two phones

Things that can only be tested with two real iPhones linked through Share. The simulator can stand in as
the second phone for some of them, but the link to it has been unreliable, and it has no mic, speaker
or AirPods. Run these when a second phone is available, then record the results in `docs/IMPROVEMENTS.md`.

**Setup:** both phones on the latest build, with offline setup done. One phone hosts (Share → show the
code), the other joins by scanning the code with the Camera app. Set a name on each. Give them different
languages, such as English on phone A and Korean on phone B.

## Phase 4.1: each person hears their own translation

| # | Do this | Expect |
|---|---|---|
| 1 | Both phones with AirPods in, read-aloud on (your own seat). A speaks English. | B hears the Korean translation in B's AirPods; A hears nothing. |
| 2 | B speaks Korean. | A hears English in A's AirPods; B hears nothing. |
| 3 | Same as 1–2, both people sitting close together. | Each phone's message list shows each sentence once (no copy heard by the other phone's mic). |
| 4 | While a translation plays in B's AirPods, check B's message list. | No new message from B's own translation. |
| 5 | Talk quietly, about 1 m apart, with AirPods. | Each phone picks up its owner's speech reliably. Linked, Relay listens on the AirPods' mic, which is new. Watch for speech being missed or cut short. |
| 6 | Take the AirPods out on one phone mid-conversation. | Listening carries on with the phone's mic, and translations play from its speaker. |
| 7 | Put them back in. | Translations move back to the AirPods. |
| 8 | One phone without AirPods, read-aloud on. | Its translations play from the speaker, and the other phone doesn't transcribe them as new messages. If it does, note it: that's the cross-talk case the AirPods mic avoids. |
| 9 | Before linking, turn on "read to the other person" while using one phone, then link. | Linked, that phone reads only into its owner's own language; the other person's toggle no longer applies. |
| 10 | Listen to a few translations in the AirPods. | Speech is clear enough. Linked, it uses the AirPods' call-quality connection; say if it's too poor. |

**Log lines worth capturing** (Xcode console or `log stream`):
- `mic: worn` once linked with AirPods in.
- `route: in ["BluetoothHFP"], out ["BluetoothHFP"]` when linked.
- `echo cancellation false` with AirPods in.

## Phase 5.2: each person's color

| # | Do this | Expect |
|---|---|---|
| 19 | A picks a color in Settings → Your name, then links with B. | B's Share screen shows A's person icon in A's color. |
| 20 | A speaks. | On both phones A's name shows in A's color, and A's message has A's color wash on A's phone. |
| 21 | A changes color mid-conversation. | New messages and B's Share screen use the new color; earlier messages keep the old one. |
| 22 | B has no color picked. | B's messages use the seat colors, as before. |
| 23 | Switch either phone's theme. | Each person's color changes shade to suit it, but stays recognizably theirs. |

## Earlier phases, never run on two real phones

Steps 2.3 and 3.x were checked with the phone hosting and the simulator as the guest, or on one phone.

| # | Step | Do this | Expect |
|---|---|---|---|
| 11 | 2.3 Correct | A edits one of A's messages. | B shows the corrected text and a new translation. B can't edit A's messages: no Edit, no Fix. |
| 12 | 2.3 Correct | A edits a message while B is still translating it. | B ends up with the corrected text's translation, not the old one. |
| 13 | 3.3 Misheard | A mumbles a sentence. | A sees "May be misheard" with Fix; B sees no marker. After A fixes it, B gets the fix. |
| 14 | 3.2 Korean level | B (Korean) sets Formal, A speaks English. | B's Korean translations come out formal, with ✓ once rewritten. Needs Apple Intelligence ready on B. |
| 15 | 3.1 Word list | A adds a name to "Words to listen for" and says it. | A's message has the name spelled right; B's translation uses it. |
| 16 | 1.3 Join link | B scans A's code with the Camera app. | "Open in Relay" joins in one tap, after A approves. |
| 17 | Cross-talk | Both phones on the table, no AirPods; A speaks. | B hides its quieter copy of A's sentence, so it shows once on both phones. |
| 18 | Leaving | B leaves the conversation. | A goes back to listening for both of its seats, and B's copy is in B's History. |
