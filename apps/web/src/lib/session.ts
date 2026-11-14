/** True once this page load has a verified session (set by a successful sign-in or the start-up check), so the splash is shown once, not on every navigation. */
let verified = false;
export const isSessionVerified = () => verified;
export const markSessionVerified = (v = true) => { verified = v; };
