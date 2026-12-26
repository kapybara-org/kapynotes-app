/// What somebody who is not signed in is told about the Pro a new account
/// starts with, in the same words wherever they meet it: Kapy AI's locked
/// card, the recaps drawer, the Pro page, the first run's Pro step, the
/// sign-in form and the note limit.
///
/// About a new account, never about signing in: an account that has had its
/// trial does not get another. Nothing in it names Kapy AI Cloud's credits,
/// because a trial has fewer of them than Pro.
String newAccountTrialLine(int days) =>
    'New accounts get $days days of Pro free, no card needed.';
