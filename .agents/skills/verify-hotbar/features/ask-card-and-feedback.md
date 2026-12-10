# The ask card and Feedback

On the second calendar day the shelf opens, a 56 pt strip above the header asks "Enjoying Hotbar?" with Send feedback, Star on GitHub and ×. It shows on every open that day until a button is pressed, and never after. Pressing one removes the strip with the header, grid and dots staying where they are on screen; Star on GitHub also opens the repository, and Send feedback also closes the shelf. Send feedback, Help › Send Feedback… and Settings › General › Feedback › Send… open the Feedback window: Idea or Bug, the message, an optional email, Include version info, Cancel and Send. Send goes out only when pressed; a failure says "Couldn’t send." with a mail link and Try Again, and nothing retries by itself. A sent form says "Thanks. Sent." with Done. Bug asks "What happened?". An email that doesn't look right keeps Send off at once; once its field loses focus it also rings red with "Check the email.", and from then on the ring and line follow each edit. The search field hides the card while it's open, and closing the search brings it back.

## Sub-features

- `M1` shows the card on day two only: day one has none, × closes it for good that day, and day three has none.
- `M2` opens Feedback from the card's Send feedback and closes it with Cancel.
- `M3` opens Feedback from Help › Send Feedback… and closes it with Cancel.
- `M4` opens Feedback from Settings, fails a send against a local listener, sends with Try Again and closes with Done.
- `M5` picks Bug, and a malformed email shows Check the email. with Send off until it's fixed (Paper 20j); Cancel sends nothing.

## How to get to it (user POV)

- Use Hotbar on two different days, or open Help or Settings while Hotbar is in front.

## Driving it with hotbar-drive

Preconditions:

- Baseline. Every run starts the app on an empty preferences domain (`launch` saves the domain in the session and `cleanup` puts it back), so the card can't show in other cases. M1 and M2 relaunch on an empty domain again, then with `HOTBAR_TODAY_OFFSET=1` (and M1 with `2`), a Debug-only shift of the app's today. M4 relaunches with `HOTBAR_FEEDBACK_URL` pointing at a listener the driver runs on localhost. Every M case relaunches on the plain fixture when it ends.

- **Card.** Run `run M1`. Day 0: a shortcut open logs no `ask_card` `shown` and the shelf has its usual height. Day 1: the open logs `ask_card` `shown`, the shelf is 56 pt taller, and AX shows "Enjoying Hotbar?" with Send feedback, Star on GitHub and a third button in the strip (Close or Dismiss by name). A click on × logs `ask_card` `close`, no `hide`, and the shelf's window loses 56 pt with its bottom edge and left edge unchanged. Another open that day and an open on day 2 show no card.
- **From the card.** Run `run M2`. The day 1 open shows the card; Send feedback logs `ask_card` `feedback`, then `feedback_opened` `ask_card`. The Feedback window (the AX window titled Feedback) is on screen, Hotbar is frontmost, and AX lists Idea, Bug, Message, Email and Cancel with Send turned off. Cancel logs `feedback_closed` and no `feedback_sent`, and the window goes.
- **From Help.** Run `run M3`. Settings opens from the gear so Hotbar owns the menu bar. A real click on Hotbar's Help menu-bar item puts the menu on screen with Send Feedback… and Hotbar Website, its Search field focused. Down, pressed until AX shows Send Feedback… highlighted (at most three times), then Return logs `feedback_opened` `help`. Cancel closes as in M2, then Settings closes.
- **Send.** Run `run M4`. The listener answers 500, then 200, and records each request. Settings › Send feedback logs `feedback_opened` `settings`. A click in the message editor and `Sent by hotbar-drive` turn Send on, with nothing sent yet. Send logs `feedback_sent` `failed`, the listener has one POST, and AX shows the failed line, the hello@gethotbar.app link and Try Again; 1.8 s later there is still one request. Try Again logs `feedback_sent` `sent`, the listener has two, and the last body is exactly `kind` `idea`, the message and `version` (app, macos, model), with no email. AX shows "Thanks. Sent." and Done; Done logs `feedback_closed` and the window goes.

- **Email check.** Run `run M5`. It relaunches with `HOTBAR_FEEDBACK_URL` on a listener that must stay unused. Settings › Send feedback opens Feedback (`feedback_opened` `settings`). A click on Bug leaves its radio button selected. The message gets `Sent by hotbar-drive` and the Email field `someone@example`; a click back in the message editor takes focus from the field, and AX shows the field's value, a `Check the email.` element and Send turned off. `.com` typed at the end of the field and focus moved away again remove the line and turn Send on. Cancel logs `feedback_closed` and no `feedback_sent`, and the listener got nothing.

## Gotchas

- Never point a run at production. Only M4 sends, and only to its own listener; M2, M3 and M5 press Cancel, and M5's listener checks nothing went out.
- The message's drawn prompt ("What’s on your mind?", "What happened?" for a bug) is hidden from AX; the editor carries it as its AX help while the message is empty. M5 shows the Bug prompt in its `bug` capture and doesn't read the help.
- The listener's URL uses localhost because App Transport Security refuses plain HTTP to an IP address from macOS 14 on.
- Help's menu is a window of Hotbar at menu level, so a click on it follows the same rule as the page menu. The click on the menu-bar item is allowed only while Hotbar is frontmost and the system-wide hit test names one of Hotbar's menu-bar items, and Down and Return go through `panelKey`, which refuses unless Hotbar holds the keyboard.
- M3 picks the item with the keyboard. In run 48408407899 a click on Send Feedback… after a click on Help closed the menu without running the item, in run 48413615998 a press, drag and release left the item unhighlighted and ran nothing, and in run 48417111565 a click on the item went to another window (the Help search's own window spans the menu). Down and Return from the focused Search field are a user's own path, and the app's item already opens Feedback, so the harness changed, not the app.
- The card's buttons are found inside the top 56 pt of the shelf, so the notice strip, which wins when both apply, would make M1 and M2 fail on a broken library. The fixture loads clean.
