export const CHECKED = '2026-12-30';

type Row = { name: string; find: string; also: string; needs: string; price: string };

type Source = { label: string; href: string };

export type Option = Row & {
  id: string;
  choose: { lead: string; rest: string };
  hotbar: { lead: string; rest: string };
  sources: Source[];
};

export const columns: { key: Exclude<keyof Row, 'name'>; label: string }[] = [
  { key: 'find', label: 'Finding apps' },
  { key: 'also', label: 'Also does' },
  { key: 'needs', label: 'Needs' },
  { key: 'price', label: 'Price' },
];

export const hotbar: Row = {
  name: 'Hotbar',
  find: 'Pages of up to 24 apps, on a shelf behind one Dock icon',
  also: 'Searches your pages, and holds files while you switch folders',
  needs: 'macOS 26 or later on Apple silicon',
  price: 'Free, open source',
};

export const options: Option[] = [
  {
    id: 'dock',
    name: 'Apple’s Dock',
    find: 'A row of icons along an edge of the screen',
    also: 'Opens a file you drag onto an app, and holds folders',
    needs: 'Comes with macOS',
    price: 'Included',
    choose: {
      lead: 'Choose the Dock if',
      rest: 'the apps you use every day fit in one row. It’s already on your Mac, and a red badge shows when an app needs you.',
    },
    hotbar: {
      lead: 'Choose Hotbar if',
      rest: 'that row is full and you want the rest grouped into pages. You keep the Dock, and Hotbar is one icon in it.',
    },
    sources: [
      { label: 'Use the Dock', href: 'https://support.apple.com/guide/mac-help/open-apps-from-the-dock-mh35859/mac' },
      { label: 'Folders in the Dock', href: 'https://support.apple.com/guide/mac-help/use-folders-in-the-dock-mchl231f08fb/mac' },
    ],
  },
  {
    id: 'spotlight',
    name: 'Apps view and Spotlight',
    find: 'Type the app’s name, or browse a grid or list by category',
    also: 'Finds files, does calculations and keeps clipboard history',
    needs: 'Comes with macOS 26 and 27',
    price: 'Included',
    choose: {
      lead: 'Choose Spotlight if',
      rest: 'you know the app’s name, or want your apps listed for you. Press Command-Space and type, or click Apps in the Dock and pick a category.',
    },
    hotbar: {
      lead: 'Choose Hotbar if',
      rest: 'you want to decide which apps sit together, and find them in the same place next time.',
    },
    sources: [
      { label: 'View and open apps', href: 'https://support.apple.com/guide/mac-help/open-apps-in-spotlight-mh35840/mac' },
      { label: 'Find things with Spotlight', href: 'https://support.apple.com/guide/mac-help/find-what-you-need-with-spotlight-mchlp1008/mac' },
    ],
  },
  {
    id: 'cooldock',
    name: 'CoolDock',
    find: 'A second Dock with apps, folders and widgets, in up to eight layouts',
    also: 'Shows weather, music, calendar and system stats, and holds files',
    needs: 'macOS 14 or later',
    price: '$14.99 for one year on one Mac, or $46.50 for a lifetime license on one Mac',
    choose: {
      lead: 'Choose CoolDock if',
      rest: 'you want live widgets next to your apps, or your Mac runs macOS 14 or 15. It works beside Apple’s Dock and can also take its place.',
    },
    hotbar: {
      lead: 'Choose Hotbar if',
      rest: 'you want a shelf of apps that stays closed until you click its icon or press your shortcut. It has no widgets.',
    },
    sources: [
      { label: 'Features, requirements and prices', href: 'https://cooldock.app/' },
      { label: 'Layouts', href: 'https://cooldock.app/docs/layout' },
      { label: 'Profiles', href: 'https://cooldock.app/docs/profiles' },
    ],
  },
  {
    id: 'launchos',
    name: 'LaunchOS',
    find: 'A full-screen grid with pages and folders, or a window in Pro',
    also: 'Renames, hides and uninstalls apps, in Pro',
    needs: 'macOS 26 or later',
    price: 'Free Basic plan. Pro is $11.99 once, for one Mac',
    choose: {
      lead: 'Choose LaunchOS if',
      rest: 'you want your apps across the whole screen, with folders. It can import the layout you had in Launchpad.',
    },
    hotbar: {
      lead: 'Choose Hotbar if',
      rest: 'you want a small shelf instead, where each page can have its own shortcut and color. It has no folders and no paid plan.',
    },
    sources: [
      { label: 'Requirements and prices', href: 'https://launchosapp.com/' },
      { label: 'Features', href: 'https://launchosapp.com/features/' },
      { label: 'Basic and Pro plans', href: 'https://launchosapp.com/support/' },
    ],
  },
  {
    id: 'raycast',
    name: 'Raycast',
    find: 'Type the app’s name in a search bar, or press a hotkey you set for it',
    also: 'Clipboard history, snippets, window management and extensions',
    needs: 'macOS 26 or later on Apple silicon, for version 2',
    price: 'Free plan. Pro is $10 a month or $96 a year',
    choose: {
      lead: 'Choose Raycast if',
      rest: 'you’d rather type than click, and want one search bar for apps, files and commands. The free plan covers all of that.',
    },
    hotbar: {
      lead: 'Choose Hotbar if',
      rest: 'you remember an app by its icon and where you put it. You can also use both.',
    },
    sources: [
      { label: 'Opening apps', href: 'https://manual.raycast.com/applications' },
      { label: 'Free plan', href: 'https://www.raycast.com/faq' },
      { label: 'Prices', href: 'https://www.raycast.com/pricing' },
      { label: 'Version 2 requirements', href: 'https://manual.raycast.com/new-in-v2' },
    ],
  },
];
