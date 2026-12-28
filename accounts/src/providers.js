/**
 * Google and Facebook. Only this service talks to them, so each needs one
 * registration for all of Holdfast's apps, and their secrets are in none.
 *
 * Each is asked for the least there is. What comes back is taken straight from
 * them over TLS, so it needs no signature check of its own.
 */

const facebookVersion = 'v27.0';

async function read(response) {
  if (!response.ok) throw new Error(`answered ${response.status}`);
  return response.json();
}

/** What a token says. Only for one that came straight from who made it. */
function said(token) {
  const body = token.split('.')[1].replaceAll('-', '+').replaceAll('_', '/');
  return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(body), (c) => c.charCodeAt(0))));
}

export const providers = {
  google: {
    label: 'Google',
    id: (env) => env.GOOGLE_ID,

    /** The page to send the browser to. */
    page: ({ id, back, state, challenge, nonce }) =>
      'https://accounts.google.com/o/oauth2/v2/auth?' +
      new URLSearchParams({
        client_id: id,
        redirect_uri: back,
        response_type: 'code',
        scope: 'openid email',
        state,
        nonce,
        code_challenge: challenge,
        code_challenge_method: 'S256',
        // On a shared computer, ask which one instead of taking the last.
        prompt: 'select_account',
      }),

    /** Who came back with `code`: their number and email address. */
    async who({ env, fetch, code, back, verifier, nonce, now }) {
      const { id_token } = await read(
        await fetch('https://oauth2.googleapis.com/token', {
          method: 'POST',
          body: new URLSearchParams({
            client_id: env.GOOGLE_ID,
            client_secret: env.GOOGLE_SECRET,
            code,
            code_verifier: verifier,
            grant_type: 'authorization_code',
            redirect_uri: back,
          }),
        }),
      );
      const who = said(id_token);
      const google = ['https://accounts.google.com', 'accounts.google.com'].includes(who.iss);
      if (!google || who.aud !== env.GOOGLE_ID || who.nonce !== nonce || who.exp * 1000 < now || !who.sub) {
        throw new Error('a token that is not for us');
      }
      return { subject: String(who.sub), email: who.email_verified === true ? who.email : null };
    },
  },

  // By its documented steps, which have no code_challenge without its newer
  // OpenID flow, still "in testing" at the end of 2026. The app's own secret
  // protects the last step either way.
  facebook: {
    label: 'Facebook',
    id: (env) => env.FACEBOOK_ID,

    page: ({ id, back, state }) =>
      `https://www.facebook.com/${facebookVersion}/dialog/oauth?` +
      new URLSearchParams({ client_id: id, redirect_uri: back, response_type: 'code', scope: 'email', state }),

    async who({ env, fetch, code, back }) {
      const graph = `https://graph.facebook.com/${facebookVersion}`;
      const { access_token } = await read(
        await fetch(
          `${graph}/oauth/access_token?` +
            new URLSearchParams({
              client_id: env.FACEBOOK_ID,
              client_secret: env.FACEBOOK_SECRET,
              redirect_uri: back,
              code,
            }),
        ),
      );
      const who = await read(
        await fetch(`${graph}/me?fields=id,email`, { headers: { authorization: `Bearer ${access_token}` } }),
      );
      if (!who.id) throw new Error('nobody');
      return { subject: String(who.id), email: who.email ?? null };
    },
  },
};
