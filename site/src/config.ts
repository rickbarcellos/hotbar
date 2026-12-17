export const LAUNCHED = globalThis.process?.env?.HOTBAR_LAUNCHED === '1';

export const SITE_URL = 'https://gethotbar.app';
export const BREW_COMMAND = globalThis.process?.env?.HOTBAR_BREW === '1' ? 'brew install --cask rickbarcellos/tap/hotbar' : undefined;
export const REPO_URL = 'https://github.com/rickbarcellos/hotbar';
export const DOWNLOAD_URL = 'https://updates.gethotbar.app/Hotbar.dmg';
export const X_URL = 'https://x.com/gethotbar';
export const DESCRIPTION = 'Hotbar for Mac keeps your apps on a shelf behind one Dock icon. Scroll to flip between pages.';
