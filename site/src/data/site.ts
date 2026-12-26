import { BREW_COMMAND, LAUNCHED } from '../config';

export type ColourwayId = 'original' | 'ivory' | 'ink' | 'graphite' | 'frost' | 'tide' | 'fern' | 'ember';

export const colourways: { id: ColourwayId; name: string }[] = [
  { id: 'original', name: 'Original' },
  { id: 'ivory', name: 'Ivory' },
  { id: 'ink', name: 'Ink' },
  { id: 'graphite', name: 'Graphite' },
  { id: 'frost', name: 'Frost' },
  { id: 'tide', name: 'Tide' },
  { id: 'fern', name: 'Fern' },
  { id: 'ember', name: 'Ember' },
];

export type App = { name: string; icon: string; bleed?: true };

export type ShelfPage = { title: string; colourway: ColourwayId; apps: App[] };

const app = (name: string, icon = name.toLowerCase().replace(/[^a-z0-9]+/g, '-'), bleed?: true): App =>
  bleed ? { name, icon, bleed } : { name, icon };

export const heroPages: ShelfPage[] = [
  {
    title: 'Everyday',
    colourway: 'original',
    apps: [
      app('Muse'), app('Notion'), app('Wispr Flow'), app('Spotify'), app('Messages'), app('WhatsApp'),
      app('Calendar'), app('Mail'), app('Reminders'), app('Dia'), app('Photos'), app('Maps'),
      app('Weather'), app('FaceTime'), app('Telegram'), app('Freeform'), app('Home'),
    ],
  },
  {
    title: 'Dev',
    colourway: 'tide',
    apps: [
      app('Rex'), app('Linear', 'linear', true), app('Devin'), app('Paper'), app('Figma', 'figma', true), app('Cursor', 'cursor', true),
      app('ChatGPT'), app('Ghostty'), app('T3 Code'), app('Orca'), app('Capy'), app('Docker'),
      app('Terminal'), app('Antigravity'), app('Android Studio'), app('Zed'), app('Xcode'),
    ],
  },
  {
    title: 'Work',
    colourway: 'fern',
    apps: [app('Notion'), app('Granola'), app('Todoist'), app('Fathom'), app('Obsidian'), app('Word'), app('Excel'), app('Screen Studio')],
  },
  {
    title: 'Setup',
    colourway: 'graphite',
    apps: [
      app('Raycast'), app('CleanShot X'), app('1Password'), app('Tailscale'), app('NordVPN'), app('Setapp'),
      app('Logi Options+', 'logi-options'), app('System Settings'),
    ],
  },
];

export const designPage: ShelfPage = {
  title: 'Design',
  colourway: 'tide',
  apps: [
    app('Figma', 'figma', true), app('Paper'), app('Freeform'), app('Final Cut Pro'), app('Motion'), app('Compressor'),
    app('iMovie'), app('Logic Pro'), app('GarageBand'), app('Blender'), app('Preview'), app('Photos'),
    app('Image Playground'), app('Font Book'), app('Digital Color Meter'), app('ColorSync Utility'), app('Screenshot'),
  ],
};

const featureRowApps: Record<string, string[]> = {
  Everyday: ['Muse', 'Notion', 'Wispr Flow', 'Spotify', 'Messages'],
  Dev: ['Rex', 'Linear', 'Devin', 'Paper', 'Figma'],
  Work: ['Granola', 'Todoist', 'Fathom', 'Obsidian', 'Screen Studio'],
  Setup: ['Raycast', 'CleanShot X', '1Password', 'Tailscale', 'Setapp'],
};

export const featurePageRows = heroPages.map((page) => ({
  title: page.title,
  apps: featureRowApps[page.title].map((name) => page.apps.find((a) => a.name === name)!),
}));

export const dockApps = {
  before: [app('Finder'), app('Claude'), app('Aside'), app('Slack'), app('Grok')],
  trash: app('Trash'),
};

export type Faq = { q: string; schemaQ: string; a: string; schemaA?: string; afterLaunch?: true };

const allFaq: Faq[] = [
  {
    q: 'What is Hotbar for Mac?',
    schemaQ: 'What is Hotbar for Mac?',
    a: 'A free Mac app that keeps your apps on a shelf behind one Dock icon. Scroll to flip between pages.',
  },
  { q: 'Is it free?', schemaQ: 'Is Hotbar for Mac free?', a: 'Yes. Free and open source, MIT licensed.' },
  {
    q: 'Does it collect data?',
    schemaQ: 'Does Hotbar collect data?',
    a: 'No tracking. The app has no analytics or identifiers. It goes online only for update checks you ask for or turn on, and feedback you write and send.',
  },
  { q: 'Which Macs does it support?', schemaQ: 'Which Macs does Hotbar support?', a: 'Apple silicon Macs on macOS 26 or later.' },
  {
    q: 'How is it different from the Dock?',
    schemaQ: 'How is Hotbar different from the Dock?',
    a: 'The Dock is one short row. Hotbar holds pages of up to 24 apps, each with its own shortcut and color.',
  },
  {
    q: 'Miss arranging apps in the old Launchpad grid?',
    schemaQ: 'Miss arranging apps in the old Launchpad grid?',
    a: 'With Hotbar, you can put up to 24 apps on each page behind one Dock icon.',
  },
  {
    q: 'Can it make pages for me?',
    schemaQ: 'Can Hotbar make pages for me?',
    a: 'Yes. In setup, or later in Settings › Pages › Organize…, Hotbar can suggest pages from the apps you use most, or sort all your apps into pages. It works on your Mac and nothing is sent to us.',
  },
  {
    q: 'Can I share a picture of a page?',
    schemaQ: 'Can I share a picture of a Hotbar page?',
    a: 'Yes. Click the page’s name, choose Copy Picture and paste the picture into a post or message. Save… saves it as a file.',
  },
  {
    q: 'How do I install it?',
    schemaQ: 'How do I install Hotbar?',
    ...(BREW_COMMAND
      ? { a: `Download it, or run \`${BREW_COMMAND}\`.`, schemaA: `Download it from gethotbar.app, or run ${BREW_COMMAND}.` }
      : {
          a: 'Download it, open the disk image and drag Hotbar to Applications.',
          schemaA: 'Download it from gethotbar.app, open the disk image and drag Hotbar to Applications.',
        }),
    afterLaunch: true,
  },
  {
    q: 'Does it need special permissions?',
    schemaQ: 'Does Hotbar need special permissions?',
    a: 'No. Even global shortcuts work without Accessibility access.',
  },
  { q: 'How fast is it?', schemaQ: 'How fast is Hotbar?', a: 'It’s built to open instantly.' },
];

export const faq = allFaq.filter((item) => LAUNCHED || !item.afterLaunch);
