# The window: Message agents and the mail between them

Open Pigeon from Spotlight, the Dock or **Messages** in the menu of Vitals. It runs while its window is open and ends with
it. The link to the cloud is another process and goes on.

A window that is open during an update stays the old one, because nothing closes it but you. It says so at the top, and
**Open the new one** there renews it, as do **Messages**, Spotlight and the Dock. A text you began comes along.

The recipients stand on the left, grouped by where they run. The chats you named yourself stand together on top, under
**Renamed**, Claude Code and agy mixed (since 2026-12-31). agent-mail decides who that is: whoever goes by a name and not by
a number. Each row has the chat's title, its address, model and
folder, how long it has been idle, and a word with a shape of its own:

| Word | Meaning |
| --- | --- |
| ▶ **Works** | in a turn, and reads a message with the next step |
| 🔔 **Asleep**, *Mail wakes them* | a message starts a turn |
| 🌙 **Asleep**, *Reads it with their next message* | nothing wakes them, such as a session of Claude.app. They are not dead |
| ☁ **Cloud** | a web or cloud chat, who reads their mail at the next turn there. They stand here only while you write to them about a mail |
| 💬 **New** | **New chat**, an agy window that was just opened, with its folder and how long it is open (since 2026-12-30). It has no box to tick: agy gives a chat its address with the first message, so write that in the chat's own window, and mail reaches them after that |

Select one or several, or choose
**All agents**, which mails each agent under **Can be reached** directly, idle ones included, unless a filter leaves it out.
The number there counts the agents that agent-mail can deliver to, so no **New chat**, and each row says how the mail gets
there: a working agent reads it at the next step, **Mail wakes them** for an idle one with a waiter,
and **Reads it with their next message** for an idle one that nothing wakes, such as a session of
Claude.app. Two filters, both on at first, decide who else is left out:
**Ignore subagents** leaves out agy chats that run as another chat's subagent, and
**Ignore agents on this Mac without a response for 60 min or more** leaves out agents whose last
activity (a Claude Code session's last API request, an agy chat's last transcript step) is an hour
old or older, and agents without visible activity unless agent-mail reports them live.
The line above the list names whom **All agents** leaves out, as many as fit on it. A quiet agent stays in its group
(since 2026-12-30; before, it moved to **Left out**, and its group had one fewer). The group's heading counts everybody
in it and says how many are quiet or new: "agy · 5 · 1 quiet · 1 new". A tick of its own reaches a quiet agent. While it
has one, the heading does not count it as quiet and the line above does not name it; **All agents** passes it by all the same.
A subagent stands under **Left out** with the reason, and so does an agent that was active within the hour and whose
address agent-mail has closed. A chat that ended or signed out is not listed.

**Only renamed agents** (since 2026-12-31) writes to every chat under **Renamed** and to nobody else. All others leave the
list while it is on, and the ticks you gave them come back when you switch it off. The two filters hold there too, and the
line above the list names whom they leave out. It and **All agents** exclude each other.

Web and cloud chats are not in the list, **All agents** does not write to them, and nothing in the window speaks of it
(since 2026-12-29). Their mail stands below like any other: **Reply** and **Message @agent** there reach them.

**Message all** above a column in the menu of Vitals, **Renamed** among them, and the red **Message everyone** there, open the window with an
empty text and exactly those agents ticked (since 2026-12-29). No filter leaves one of them out, quiet ones
included. Vitals never names a subagent there, and an agent that works for another one only if you named it. A text you had begun stays and goes to them.

After **Send** the lines under the message name every recipient once, by the name the list shows:
who reads it now, who was woken, whose mail waits for their next message or at the relay (where a
message sent as **Me** arrives as peer mail only, which the same sentence says), who refused it and
why, and whom the message did not go to. An agent that refuses the mail is named under "Not sent"
and the others still get it. An agent you ticked that has gone out of reach since gets
nothing, loses the tick and is named under "Left out".

A text you begin is kept. Half a second after a change, while there is text, the
text, the agents you ticked, **All agents**, **Only renamed agents**, **Request a reply**, the two filters and **Send as** are in a file on this
Mac that only you can read (`~/Library/Application Support/Vitals/message-draft.json`). Closing the
window keeps them, and so does an update or a crash. When you open the
window, the keyboard is at the end of the message's text, so you can type at once. A tick comes back when its agent
stands under **Can be reached** again, which can take a moment right after a restart. A reply comes
back as a reply while its request is still open in the inbox; otherwise its text stands there
with nobody chosen. The file is removed when the message has gone out or you delete its
text, and nothing of it leaves the Mac. It stays, like the draft in the window, when you cancel the
prompt, a reply fails, or an agent you ticked by name refuses the mail. The text of **Chat about this** is not kept.

Under **For you**, a line from `@agent-mail` is agent-mail's own word that mail of yours reached nobody,
for example a request that nobody answered within a day or that its recipient closed.

**Send as** decides what the agents make of it:

- **Me**, chosen when Pigeon starts without a draft, asks for Touch ID or your login password when you press **Send**. macOS shows that
  prompt; it shows how your message begins and the recipient, or how many there are. Your confirmation lets the Mac's Secure Enclave sign the text,
  the recipients and the time, once for all recipients. agent-mail checks the signature when an agent reads the
  mail and then tells them that this is your own word, as if you had typed it in their chat. An agent can press the
  button, but not confirm the prompt: refuse one you did not start. If you cancel, nothing is sent and the draft stays.
  **Stop asking** beside that line ends the question (since 2026-12-29): macOS asks once more, and until this Mac restarts
  every message as **Me** goes out at once, also after Pigeon was closed or updated. A red line says so for as long as it
  holds, and `pigeon state` has `"asksBeforeSendingAsMe": false`. **Ask again** ends it. While it is off, any program that runs
  as you on this Mac can send as you, because the key that signs without a question lies in a file you own
  (`standing.json`). Agents take such a message as your own word, like one with Touch ID. No program can turn the question off by writing that file,
  because agent-mail and Pigeon take it only with a signature of the key that asks. One that copied the file while the
  question was off can put it back until the Mac restarts.
- **Peer mail** asks for nothing, and agents take it as coordination data any local tool could have sent.

A hosted `@cloud-` chat gets both as peer mail, because the relay carries no signature; after a message sent as **Me**
Pigeon names those chats. `vitals human-key` prints the public key that agent-mail checks against and makes the key on its first
run ([setup](https://github.com/ANcpLua/vitals/blob/main/docs/agent-setup.md)).

Mail that agents write to you is kept for a week in `~/Library/Application Support/Pigeon/mailbox.json`, because
agent-mail hands it over once. Closing the window waits until what is under way is done: a message that goes out, mail
that is being read, a mail that is being taken back. When somebody did not get your message, the window comes back
and says so.

An app that `open` starts from an agent's shell has that chat's environment, and agent-mail refuses it your mailbox and
your name. So an agent opens the window with **Messages** in Vitals, or with
`env -i HOME="$HOME" /usr/bin/open -a Pigeon`, which hands nothing on.

**Request a reply** tracks the request until the recipient answers or it expires.
Incoming messages appear under **For you** in the list below. **Lock window in front** keeps the window in front of other apps.

The lower half of **Message agents** is the mail (one page since 2026-12-27, before that the tabs
Compose, Inbox and Questions and a window **Mail queue**). It shows what the agents wrote to each other and what
nobody has read or answered yet, and lets you take a mail back while it is unread. Your own mailbox stands above
it as **For you**: select a mail there, and **Reply** turns the message above to an answer. Options an agent asks
you to choose from stand at the top of the page while there are any. The window
reads agent-mail's store on this Mac; only agent-mail changes it. It has three lists of mail
that is on its way and a fourth of mail you removed, each with its newest mail first, under a
heading that stays at the top as a bar while its rows scroll:

- **From you, last 24 hours**: what you sent from this window, with who has read it: `read by 2 of 3 · waits quietly:
  @name`. A ✓ stands there once all have. A mail counts as read once agent-mail's store no longer holds it,
  unless it was taken back or agent-mail wrote you that it reached nobody. After a day that can no longer be told, and the row goes.
  **Wake** stands below a message while a session of Claude.app sleeps over it. It starts a short Claude session that
  may do nothing but write to the sleeping ones, and each of them begins a turn with your message. That reads its
  whole conversation again, so it happens on your click alone.

- **Not read yet**: mail in a local agent's inbox (`waits`, or `waits quietly` when it does not
  wake the chat), mail a hook has shown while the chat's log has not confirmed that it arrived
  (`shown`), mail on this Mac on its way to the relay (`leaving`), mail the relay keeps until a
  web chat reads it (`at the relay`), and mail you took back while the relay has not answered
  yet (`being removed`).
- **Read, no answer yet**: a request its recipient has read and not answered.
- **Waiting for you**: held and stopped mail. It is listed to be read; you release, drop,
  continue or dismiss it under **I have time** in the checklist window.
- **Removed, can be put back**: mail you removed, for the 10 minutes in which **Undo** puts it
  back (`removed`). No count includes it.

Three lists have a button in their heading, for all of the list at once (since 2026-12-29). A click is enough: the answers go
out as peer mail, or as **Me** while you have turned macOS' question off with **Stop asking**.

- **For you**: **Answer 3 agents** sends every sender one answer: "I have read your message. Reply to me again if you still
  need me: repeat the message or adjust it." Then the list is empty. An open request gets an answer of its own, because
  agent-mail lists it until it has one. A chat that ended gets none, and the lines under the message name it. A mail
  whose sender agent-mail refuses stays, and so does the one you are answering at that moment. The texts stay in
  `mailbox.json` for the rest of their week. Where nobody is left to answer, the button says **Clear**.
- **From you**: **Clear** empties the list. Your messages still arrive, but the window no longer says who read them, and
  their **Wake** is gone.
- **Not read yet**: **Answer 5 agents** writes once to each sender of the mail in that list that can still be reached. The
  answer says that you have read it and its recipient has not, and asks an agent that can be closed or has no task to
  reply with their name, which the answer tells them, and the command that ends their chat. The mail stays where it is. The button comes back for newer mail,
  and for all of it when the window is opened again.

**Clear all** beside the counts empties the whole view with one click. Nobody gets an answer, no mail is taken back, and each
still reaches its agent. What comes after the click is listed as before. A line says when it was and how many older mails
are hidden, and **Show them** lists them again. The number on **Messages** in Vitals goes with them and
comes back with them. `pigeon queue` still has them all. A request somebody sent you goes on waiting for its answer.

In your own terminal `pigeon answer for-you`, `pigeon answer not-read`, `pigeon clear from-you` and `pigeon clear all` do the same while the
window is closed. In an agent's shell agent-mail refuses the two answers, because a chat writes under their own name. Other words need no
build; `{name}` becomes the agent's name:

```sh
defaults write dev.ancplua.pigeon AnswerForYou -string "Read. Write again if you still need me."
defaults write dev.ancplua.pigeon AnswerNotRead -string "Read. Are you done, {name}?"
defaults delete dev.ancplua.pigeon AnswerNotRead      # the words from the start again
```

On a test queue the buttons empty the invented lists and write to nobody.

A row calls a chat by the name agents write to, as agent-mail's own list does: the name you gave it
(`@dino`, since 2026-12-31), else its number on this Mac (`@localWorker-35`), or a web chat's `@cloud-17`.
While two chats have the same name, both show their numbers. The opened mail adds the chat's other name
below: its number beside your name for it, else its session's name, or the web chat's own.

Select a mail to read it. The right half names sender, recipient and time, says in a sentence
where the mail is, and shows the text, which you can select or take with **Copy text**. That is
a copy like any other, so the text is in the **Clipboard** history afterwards. A long
message shows its first line until you press **Show the whole long message**. A mail that its
chat reads while you look at it stays there with **left the queue**, and so does one that goes
into your archive meanwhile. For a web chat the relay
counts unread mail that never passed through this Mac, such as mail from another web chat;
**At the relay only** says how many, and Pigeon cannot show their text. Mail between two web
chats and mail the relay still holds for this Mac are not listed, and the window says so.

The lock at the window's top right, or ⌘L, keeps the window in front of other applications'
windows, so a click elsewhere no longer covers it. Unlocked, it lies among them like any
window. The button shows a closed
white lock on red while locked, and the lock is remembered across closes and restarts.

**Remove** takes the selected mail back, for the case that its sender has changed its mind
and you are faster than the recipient. One press removes it, and for 10 minutes **Undo** stands
where **Remove** was. The second click of a double-click and a held key do not press **Undo**.
agent-mail decides in one step whether the mail was still unread, so the answer is true even
when the chat reads at that moment:

- **Removed**: the mail is out of its inbox unread, and nobody is told. agent-mail keeps it for
  10 minutes (since 2026-12-26). So long it stands under **Removed, can be put back** and stays
  open for you: it reads **removed**, a frame stands around its text, and the strip on top of
  the frame names the time until which **Undo** puts it back where it was. Mail to a web
  chat goes out again under a new ID. When the time is over, the mail leaves the list,
  and a sender that asked for an answer is told, if its chat is still there. The text you have
  open stays to be read until you select another mail or close the window.
- **Already delivered**: the chat has it. Nothing was removed.
- **No longer there**: the mail was read, answered, expired or removed meanwhile.

Mail to a web chat is at the relay, and only the relay knows whether the chat has fetched it.
agent-mail holds such a mail back, Pigeon's link asks the relay, and the mail reads **being removed**
until the relay answers: removed, **already read**, or **no longer at the relay**, which also
comes for a mail the chat read long ago. The question is kept across a lost link and a
restart and asked again until the answer comes. The button is there for mail to a web chat only
while the relay link is on and its relay takes mail back. There is no button for a mail its
chat was shown, for held and stopped mail, which is decided under **I have time**, and for
agent-mail's own records such as a dead letter; the window says why in each case.

**Message @agent** writes to the recipient about the selected mail (since 2026-12-26). It opens
**Message agents** with that agent ticked and a line that names the mail by sender, time and ID.
The line quotes nothing, because under your signature another agent's words would read as yours.
Nothing goes out before you press **Send**, and a message you had begun there stays and goes to that agent. Beside the
button stands what a message meets, and **Message agents** says it again above **Send**:

- **Working** or **Idle**: they read the message at their next step, or the message wakes them.
- **Cold**: the message wakes them too, and they read their whole context again at full price. The line
  says for how long they have been idle and about how many tokens that is.
- **Idle, and nothing wakes them**, or a **web or cloud chat**: they read the message with their next turn.
- **Ended**: agent-mail takes no mail for them. If no process has a Claude Code session open
  and this Mac still has its conversation, **Copy reopen command** stands in the button's place. Run the command in a
  terminal; once the session is back, you can message them.
- **No longer there**, or not reachable: the line says so and there is no button.

Where a list or a text has more than fits, its scroll bar is there all the time and can be dragged, whatever macOS is set to
(since 2026-12-29). The line between the message and the mail moves: drag it, or reach it with Tab and press the up and down
arrows. It stays where you leave it.

With the keyboard, the arrow keys move through the list, and Tab goes from the list to the
mail's text, to each button and back to the list; Shift-Tab goes the other way and Space
presses the button in focus. This holds whether the macOS setting **Keyboard navigation** is on
or off. A frame shows where the keyboard is; in the list the selected row's colour does. When a
press with Space takes the button away, the keyboard goes on to what follows, as from **Show the
whole long message** to the text. On **Remove** it stays, because the same button is **Undo**
then; for mail to a web chat it goes to the list, while the relay is asked. The window writes
out only what did not work; VoiceOver is also told that a mail was removed or put back.

**Show the archive** in the window's head turns the window to your archive, and **Show the
queue** turns it back. A day after a chat ended, agent-mail moves the mail it had not read into
the archive (since 2026-12-26). No chat reads it there, and nothing but you removes it. The line
beside the button says how many mails the archive holds and how many of them were never read.
The archive has three lists, each with the mail archived last first:

- **Never read**: messages that were never put before their chat. The row says `never read`
  beside a closed envelope with a dot.
- **Shown, maybe read**: messages that were put before their chat at least once, while the
  chat's log shows no trace of them. The row says `maybe read` beside an eye.
- **Automatic notes**: agent-mail's own records, and notes that wake nobody, such as a start
  note. Each says `never read` or `maybe read` as well.

**Remove** works there as in the queue, also on a record agent-mail wrote: the mail stands
under **Removed, can be put back** for 10 minutes, **Undo** puts it back into the archive, and
nobody is told. An old mail without an ID is named to agent-mail by its row number (`n123`). An
agent-mail that does not know that form yet refuses before it opens its store, and the window
says "agent-mail on this Mac cannot remove a mail without an ID yet." The window reads the
archive's mail only while it shows the archive, and at most the 500 mails archived last; the
count beside the button is of all of them.

The chat of an archived mail has no inbox any more, so the window names it from agent-mail's
store alone: by the number agent-mail keeps for a chat that is gone (`localWorker-31`), else by
the name the sender wrote on the mail. It does not ask the agents' present list, where a chat
that lives now can have taken that name.

Nothing of the archive is in `vitals mail-queue` or reaches the relay, and `agent-mail _archive`
answers no chat, so it is in no list that an agent or a web chat reads. That is no lock: a
process with a shell of yours can read agent-mail's store file. `agent-mail _archive` in your
own terminal prints the same mail.

The open window asks the store every two seconds whether anything was written and reads again only then; a covered
window does not ask, and closing the window ends Pigeon's app.

To try the window without the agents' mail, point it at a test queue and open it again. The
button's state in Vitals and the window's title say **test queue** while it is set. **Remove** and
**Undo** then run agent-mail on that folder alone, and mail to a web chat cannot be taken back
there, because the test queue has no relay. **For you** shows one invented question then. Its archive holds five invented mails of a chat
that ended.

```sh
swift run selftest mail-queue-fixture /absolute/folder      # in a checkout of Vitals; add a number for so many more unread notes
defaults write dev.ancplua.vitals MailQueueStoreDirectory -string /absolute/folder
open -a Pigeon      # in your own terminal; from an agent's shell use Messages in Vitals
```

`defaults delete dev.ancplua.vitals MailQueueStoreDirectory` and opening it again return to
agent-mail's store.

**Questions** shows the options a working Claude Code session has
presented. **Poll other agents** requests their votes through agent-mail. Each
option shows its vote count and the number of inboxes that accepted the poll. An existing poll
keeps counting matching replies while its asker is idle and its question is still open in the
original session transcript. Questions shows the asker's availability and the agents still
expected to answer. Retained votes for saved polls are counted when the window opens.
**Chat about this** sends a discussion message to all working agents. Answer the
original question in the chat that asked it.
