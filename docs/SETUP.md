# Setting up Glidepath

The app works right away with sample data and accounts you add by hand. The steps below are for connecting real banks.

Never put a Plaid secret, access key or encryption key in this repository. It is public.

## 1. Install the app

1. Download [FinanceApp.ipa](https://github.com/surproductions/FinanceApp/releases/latest/download/FinanceApp.ipa).
2. Sign and install it with your sideloading tool. Install updates over the old app. Deleting the app deletes your categories, limits, paid bills and hand-added accounts.

## 2. Supabase

1. Make room for a project. The Free plan allows two active projects, so pause one or upgrade.
2. Create a project. Any region near you is fine.
3. In the app, open **Settings → Connections**, or **Connect my accounts** on the first screen. Tap **Create the two server keys**. Keep that screen open.
4. In Supabase, open **Edge Functions → Secrets** and add:

   | Name | Value |
   | --- | --- |
   | `APP_ACCESS_KEY` | copied from the app |
   | `TOKEN_ENCRYPTION_KEY` | copied from the app |
   | `PLAID_CLIENT_ID` | from Plaid, step 3 below |
   | `PLAID_SECRET` | the **Sandbox** secret for now |
   | `PLAID_ENV` | `sandbox` |

   Never change `TOKEN_ENCRYPTION_KEY` once a real bank is connected. The saved connections could not be read again, and each one would be used up.
5. Install the tables and the function. On a computer with the [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started), in this folder:

   ```sh
   supabase login
   supabase link --project-ref YOUR_PROJECT_REF
   supabase db push
   supabase functions deploy finance-api --no-verify-jwt
   ```

   `--no-verify-jwt` is right here: the function checks your access key itself on every call.
6. Back in the app, enter `YOUR_PROJECT_REF.supabase.co` and tap **Connect**.

The Free plan pauses a project after about a week without use. If the app says it cannot reach the server, restore the project in Supabase.

## 3. Plaid

1. Create an account at [dashboard.plaid.com](https://dashboard.plaid.com/) and verify your email.
2. Copy the client ID and the **Sandbox** secret from **Developers → Keys** into Supabase.
3. Under **Developers → API**, add this to **Allowed redirect URIs**:
   `https://YOUR_PROJECT_REF.supabase.co/functions/v1/finance-api/oauth-return`
4. Add the same address in Supabase as the secret `PLAID_REDIRECT_URI`. Banks such as Chase that open their own app use it to return to Glidepath.
5. Test with a pretend bank. In the app tap **Bank or card**, pick any bank, and sign in as `user_good` with the password `pass_good`. Then try **Brokerage or retirement**.

## 4. Real banks

You have ten connections on Plaid's Trial plan, and a disconnected one is not given back.

1. In Plaid, apply for the [Trial plan](https://dashboard.plaid.com/trial-plan).
2. In Supabase, change `PLAID_SECRET` to the **Production** secret and `PLAID_ENV` to `production`. Do both before connecting anything. Test connections disappear from the app by themselves.
3. Connect one bank first and check that it loads before adding others.

One sign-in at a bank is one connection, however many accounts it has. Afterwards:

- If a bank stops updating, use **Sign in again**. Do not disconnect and reconnect.
- For another account at the same bank, use **Add or remove accounts here**.

## Running the Sandbox test

The test links, loads, breaks, repairs and disconnects a pretend bank and a pretend brokerage, against the real Plaid Sandbox. It refuses to run in production.

On GitHub: under **Settings → Secrets and variables → Actions**, add `PLAID_CLIENT_ID` and `PLAID_SANDBOX_SECRET`. Then, once this work is merged to `main`, open **Actions → Plaid Sandbox → Run workflow**.
