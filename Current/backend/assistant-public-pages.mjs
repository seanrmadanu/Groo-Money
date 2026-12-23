import { appName, shell } from './assistant-pages.mjs';

const escape = value => String(value).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const updated = 'December 22, 2026';
const section = (title, ...text) => `<h2>${title}</h2>` + text.map(line => `<p>${line}</p>`).join('');

/** Public pages the Claude and ChatGPT directories ask for. Nothing shows until a publisher and contact are set. */
export function publicPage(name, { publisher, contact, base, nonce }) {
  if (!publisher || !/^[^\s@]+@[^\s@]+$/.test(contact ?? '')) return null;
  const who = escape(publisher), mail = `<a href="mailto:${escape(contact)}">${escape(contact)}</a>`;
  const pages = {
    privacy: ['Privacy policy', `<p class="muted">Updated ${updated}</p><p>${appName} is a budgeting app for iPhone, made by ${who}. This says what it keeps, where, and who else sees it.</p>`
      + section('What the app keeps', 'Your sign-in email and name. Your budget: accounts, balances, purchases, bills, groceries and notes. Receipts and profile photos stay on your phone.')
      + section('Banks', 'If you connect a bank, you sign in through Plaid. We never see your bank password. We get account names, balances and purchases. The key that lets us update them is stored encrypted on our server. We can’t move money.')
      + section('Claude and ChatGPT', 'This is off until you tap Allow. We then keep an encrypted online copy of your budget, so the AI you chose can read it and make the changes you ask for.', 'The AI can see balances, bank names, purchases, bills, groceries, notes and your profile name. We leave out bank logins, account and card numbers, receipt files and photos. We also try to remove numbers like these from notes, but please don’t type passwords there.', 'What Claude or ChatGPT does with what it reads is covered by Anthropic’s or OpenAI’s own privacy policy. We don’t receive your conversation, only the requests the AI sends us.', 'A connection ends after 30 days, or as soon as you disconnect it.')
      + section('Optional features', 'Subscription emails: if you connect Gmail, your phone reads matching emails itself. We don’t get your emails. A short preview and details such as the price are saved in your budget, and are part of the online copy if you connect an AI.', 'Weather: if you allow location, your phone sends an approximate location to the US National Weather Service. We don’t get it.')
      + section('Who helps us run it', 'Google Firebase for sign-in, Cloudflare for our servers and Plaid for banks. We don’t sell your information, show ads or use it to train AI.')
      + section('How long we keep it, and deleting it', 'We keep your information until you delete it. Disconnecting an AI stops its access but keeps the online copy.', `To delete, open Settings, then Privacy &amp; Delete Data, then Delete All My ${appName} Data. That removes the budget from your phone, the online copy, and our access to your banks. Backups you saved yourself are yours to delete.`, `Your sign-in stays after that. Email ${mail} and we’ll delete it too.`)
      + section('Children', `${appName} isn’t meant for children under 13.`)
      + section('Questions', `Email ${mail}. If this policy changes, we’ll update this page and its date.`)],
    terms: ['Terms of use', `<p class="muted">Updated ${updated}</p><p>These are the rules for using ${appName}, made by ${who}.</p>`
      + section('What it is', `${appName} helps you keep a budget. It isn’t a bank, and it doesn’t give financial, tax or legal advice. It can’t send payments or move money.`)
      + section('Check what matters', 'Balances and purchases can be late or wrong, and an AI can make mistakes. Changes an AI makes are saved right away and show which AI made them. Check your bank before you rely on a number.')
      + section('Your account', 'Use your own accounts and keep your password private. You can disconnect an AI, disconnect a bank or delete your data at any time.')
      + section('Fair use', 'Don’t try to break in, overload the service or see anyone else’s information.')
      + section('No promises', `${appName} is provided as it is, without a guarantee that it will always work. As far as the law allows, ${who} isn’t responsible for losses that come from using it.`)
      + section('Questions', `Email ${mail}.`)],
    support: ['Help', `<p>Email ${mail} and tell us what happened. Please don’t send passwords or card numbers.</p>`
      + section('Connect an AI', `<a href="${base}/connect/claude">Connect Claude</a>`, `<a href="${base}/connect/chatgpt">Connect ChatGPT</a>`)
      + section('Try asking', '“How much can I still spend on groceries this month?”', `“Add eggs to my ${appName} grocery list for today.”`, '“I spent $12 on lunch today. Put it under eating out.”')
      + section('Stop sharing', 'In the app, open Settings, then AI Connections. Tap Connected, then Disconnect.')
      + section('More', `<a href="${base}/privacy">Privacy policy</a>`, `<a href="${base}/terms">Terms of use</a>`)],
  };
  const [title, content] = pages[name];
  return shell(`${title} · ${appName}`, nonce, `<h1>${title}</h1>${content}`);
}
