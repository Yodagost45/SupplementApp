# App features

What the app can do today, in plain language. Every pull request that adds,
changes or removes a feature updates this file too: add it to the right
section, and add a line to the [history](#history) at the bottom.

Features marked **Subscribers** need a subscriber or admin account.

## Getting around

- **Bottom navigation bar** with five sections: News feed, Forum, Search,
  Calendar and Profile. Forum, Search and Calendar are placeholders for now.
- **Guest browsing**: people can open the app without an account. Calendar and
  Profile show a sign-up pop-up; the other sections stay open.

## Accounts

- **Sign up and sign in** with email or Google.
- **Edit profile**: change the display name, manage sign-in methods, or delete
  the account.
- **Sign out** from the profile menu.
- **Account types**: basic (every new account), subscriber and admin. Admins
  get everything subscribers get. Users can't change their own type.

## Profile

- **Header** with picture, name and three stats: answers generated, supplement
  streak and karma. The stats show zero until they are tracked.
- **Five tabs**: Quizzes, Generated answers, Past searches, Posts and comments,
  and Calendar stats. Only Quizzes has real content so far.
- **Generate Results** (**Subscribers**): one button that uses the latest saved
  answers from every active quiz.
- **Calendar stats** (**Subscribers**): monthly numbers, a calendar of the
  month and a doses-per-week graph. The layout is there, but the numbers stay
  at zero until supplement tracking is built.
- **Server warning**: a message with a Retry button when the recommendation
  server can't be reached.

## Quizzes

- **List of available quizzes** with the number of questions in each.
- **Seven question types**: single choice, multiple choice, text, slider, date,
  drag-to-rank, and number with optional units.
- **Progress bar** showing how much is answered. Tapping it jumps to the next
  unanswered question.
- **Save** at any point, even with questions left unanswered.
- **Saved answers fill in** when a quiz is reopened.
- **Generate Results** (**Subscribers**): saves the quiz, then generates results
  from the latest answers to every active quiz.
- **Buttons that stay put**: Generate Results and Save stay at the bottom of the
  screen while the questions scroll.

## Results

- **Personalised supplement suggestions** written by AI from the user's answers
  and the app's own reference documents.
- **Live progress**: shows each search of the documents as it happens.
- **Each suggestion** has a priority, how strong the evidence is, the reasoning,
  and where they apply, the dose, cautions and source documents.
- **Not covered**: lists concerns the documents can't answer.
- **Medical disclaimer** always visible at the bottom.
- **Selectable text**, so results can be copied.

## News feed

- **Published articles**, newest first, open to everyone including guests.
- **Refresh** by pulling down or with the button.
- **Full article page** with its own styling and selectable text.

## Admin tools

In the profile menu, for admins only.

- **Manage documents**: upload, list and remove the reference documents that
  results are based on (text and Markdown files).
- **Edit questionnaires**: create, edit and delete quizzes; add, remove and
  reorder questions; and get told what needs fixing before saving.
- **Edit news**: create, edit and delete articles.
  - Drag tags onto the article to build it, then tap a block to edit it or
    drag it to move it.
  - Style the article with CSS and see it in a live preview, with warnings for
    CSS that won't work.
  - Keep an article as a draft, publish it, or unpublish it.

## Not built yet

These are visible in the app as placeholders.

- Forum
- Search
- Calendar and supplement tracking
- Subscribing and payment: the Subscribe page says "coming soon"
- The Generated answers, Past searches, and Posts and comments profile tabs
- Real numbers for the profile stats and Calendar stats

## History

Newest first. The date is when the feature reached `main`.

| Date | Feature | Pull request |
| ---- | ------- | ------------ |
| 2026-12-25 | Quiz progress bar | #10 |
| 2026-12-25 | Selectable text in articles and results | #9 |
| 2026-12-21 | News feed and the admin news editor | #8 |
| 2026-12-21 | Sign-up pop-up for guests on Calendar and Profile | #7 |
| 2026-12-21 | Guest browsing, account types and subscriber-only features | #6 |
| 2026-12-21 | Redesigned profile page with five tabs | #5 |
| 2026-12-21 | Bottom navigation bar | #4 |
| 2026-12-21 | Generate Results and Save buttons on quizzes, saved answers filled in, and Generate Results on the profile | #3 |
| 2026-12-16 | AI supplement results, reference document manager, questionnaire editor, and Date, Ranking and Number questions | #1 |

Sign-in and the first questionnaires came before pull requests were used.
