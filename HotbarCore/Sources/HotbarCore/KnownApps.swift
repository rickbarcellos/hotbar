/// The apps Hotbar can place without asking anyone, by bundle ID in lowercase. It's checked before an app's own category,
/// because many popular apps declare none, or one too broad to sort by. A miss costs an app its better page, nothing more.
/// The IDs were checked against Homebrew's public cask data, the App Store and a clean macOS 26.
enum KnownApps {
    static func theme(_ bundleID: String) -> PageTheme? {
        let id = bundleID.lowercased()
        return themes[id] ?? families.first { id.hasPrefix($0.prefix) }?.theme
    }

    /// Vendors whose apps share a page, and whose IDs change with the version or the edition.
    private static let families: [(prefix: String, theme: PageTheme)] = [
        ("com.adobe.", .create), ("com.seriflabs.", .create), ("com.techsmith.camtasia", .create),
        ("net.telestream.screenflow", .create), ("com.ableton.", .create), ("org.gimp.", .create),
        ("com.blackmagic-design.davinciresolve", .create),
        ("com.jetbrains.", .code), ("com.apple.dt.", .code),
        ("com.apple.iwork.", .work), ("com.culturedcode.things", .work), ("com.devon-technologies.think", .work),
        ("com.parallels.desktop", .utilities), ("com.vmware.fusion", .utilities), ("com.macpaw.cleanmymac", .utilities),
        ("com.surteesstudios.bartender", .utilities), ("com.bjango.istatmenus", .utilities),
    ]

    static let themes: [String: PageTheme] = {
        var themes: [String: PageTheme] = [:]
        for (theme, list) in lists {
            for id in list.split(whereSeparator: \.isWhitespace) { themes[String(id)] = theme }
        }
        return themes
    }()

    static let lists: [(PageTheme, String)] = [
        (.everyday, """
        com.apple.safari com.apple.mail com.apple.ical com.apple.mobilesms com.apple.notes com.apple.reminders com.apple.photos
        com.apple.facetime com.apple.mobilephone com.apple.maps com.apple.weather com.apple.addressbook com.apple.findmy
        com.apple.home com.apple.clock com.apple.stocks com.apple.journal
        com.google.chrome com.google.chrome.beta com.google.chrome.dev com.google.chrome.canary org.chromium.chromium
        org.mozilla.firefox org.mozilla.firefoxdeveloperedition org.mozilla.nightly com.microsoft.edgemac com.brave.browser
        company.thebrowser.browser company.thebrowser.dia com.vivaldi.vivaldi com.operasoftware.opera com.operasoftware.operagx
        com.duckduckgo.macos.browser com.kagi.kagimacos org.torproject.torbrowser app.zen-browser.zen
        io.gitlab.librewolf-community.librewolf net.librewolf.librewolf net.imput.helium ai.perplexity.comet com.openai.atlas
        net.waterfox.waterfox net.mullvad.mullvadbrowser ru.yandex.desktop.yandex-browser at.studio.asidebrowser
        net.whatsapp.whatsapp ru.keepcoder.telegram com.tdesktop.telegram com.hnc.discord dev.vencord.vesktop
        app.legcord.legcord org.whispersystems.signal-desktop com.viber.osx com.tencent.xinwechat
        com.tencent.qq jp.naver.line.mac com.kakao.kakaotalkmac com.automattic.beeper.desktop im.riot.app
        com.ferdium.ferdium-app org.mozilla.thunderbird com.readdle.sparkdesktop com.mimestream.mimestream
        com.superhuman.electron ch.protonmail.desktop com.flexibits.fantastical2.mac com.google.googleearthpro
        """),
        (.work, """
        com.apple.preview com.apple.freeform com.apple.textedit com.apple.stickies com.apple.dictionary
        com.tinyspeck.slackmacgap com.microsoft.teams com.microsoft.teams2 us.zoom.xos cisco-systems.spark
        com.webex.meetingmanager com.tencent.meeting com.electron.lark com.larksuite.larkapp com.alibaba.dingtalkmac
        com.tencent.weworkmac mattermost.desktop
        notion.id com.cron.electron md.obsidian com.linear com.todoist.mac.todoist com.electron.asana com.clickup.desktop-app
        com.atlassian.trello com.formagrid.airtable com.electron.realtimeboard com.super-productivity.app com.anytype.anytype
        com.electron.logseq net.cozic.joplin-desktop com.evernote.evernote net.shinyfrog.bear com.lukilabs.lukiapp
        pro.affine.app com.appflowy.appflowy.flutter com.ulyssesapp.mac pro.writer.mac abnerworks.typora com.zettlr.app
        com.chabomakers.antinote com.goodnotesapp.x com.gingerlabs.notability com.bloombuilt.dayone-mac
        com.microsoft.word com.microsoft.excel com.microsoft.powerpoint com.microsoft.outlook com.microsoft.onenote.mac
        com.microsoft.to-do-mac org.libreoffice.script asc.onlyoffice.onlyoffice com.kingsoft.wpsoffice.mac.global
        com.adobe.reader com.adobe.acrobat.pro com.readdle.pdfexpert-mac net.sourceforge.skim-app.skim org.zotero.zotero
        net.ankiweb.anki net.ankiweb.dtop com.granola.app com.loom.desktop com.goodsnooze.macwhisper
        com.anthropic.claudefordesktop com.openai.chat com.google.geminimacos ai.perplexity.macv3 com.microsoft.m365copilot
        com.kangfenmao.cherrystudio xyz.chatboxapp.app com.anythingllm com.grammarly.projectllama
        com.linguee.deeplcopytranslator com.toggl.daneel com.getharvest.harvestxapp
        com.tradingview.tradingviewapp.desktop org.gnucash.gnucash com.jgraph.drawio.desktop com.chocoford.excalidraw
        """),
        (.create, """
        com.apple.imovieapp com.apple.garageband10 com.apple.fontbook com.apple.generativeplaygroundapp com.apple.photobooth
        com.apple.voicememos com.apple.finalcut com.apple.logic10 com.apple.motionapp com.apple.compressor
        com.apple.mainstage3 com.pixelmatorteam.pixelmator.x
        com.figma.desktop com.bohemiancoding.sketch3 com.canva.canvadesktop com.canva.affinity com.framer.electron
        org.blenderfoundation.blender org.inkscape.inkscape org.krita org.darktable com.ximian.pinta net.scribus
        com.lemon.lvoverseas com.capcut.capcut com.meltytech.shotcut org.kde.kdenlive
        no.mifi.losslesscut-mac fr.handbrake.handbrake com.obsproject.obs-studio com.timpler.screenstudio com.wulkano.kap
        com.reincubate.macos.cam com.elgato.camerahub com.insta360.studio
        org.audacityteam.audacity org.audacityteam.audacity4 com.cockos.reaper org.musescore.musescore com.ocenaudio
        com.rogueamoeba.audiohijack com.rogueamoeba.loopback net.pornel.imageoptim org.upscayl.app com.liuliu.draw-things
        com.superhighfives.pika com.xnview.xnview
        com.freecad.freecad org.openscad.openscad org.qcad com.librecad.librecad com.eteks.sweethome3d
        com.bambulab.bambu-studio com.softfever3d.orca-slicer com.prusa3d.slic3r nl.ultimaker.cura
        """),
        (.code, """
        com.apple.sfsymbols com.apple.iphonesimulator com.apple.filemerge com.apple.playgroundsmac com.apple.testflight
        com.microsoft.vscode com.microsoft.vscodeinsiders com.vscodium com.todesktop.230313mzl4w4u92 dev.zed.zed
        com.exafunction.windsurf dev.kiro.desktop com.google.antigravity com.google.antigravity-ide com.openai.codex
        ai.opencode.desktop com.conductor.app com.sublimetext.3 com.sublimetext.4 com.sublimemerge com.panic.nova
        com.barebones.bbedit com.coteditor.coteditor com.uranusjr.macdown app.cyan.markedit org.gnu.emacs org.vim.macvim
        com.neovide.neovide com.qvacua.vimr com.google.android.studio cc.arduino.ide2 com.rstudio.desktop
        co.posit.positron com.unity3d.unityhub org.godotengine.godot com.xcodesorg.xcodesapp org.qt-project.qtcreator
        com.mitchellh.ghostty com.googlecode.iterm2 dev.warp.warp-stable net.kovidgoyal.kitty org.alacritty
        com.github.wez.wezterm org.tabby co.zeit.hyper com.cmuxterm.app com.termius-dmg.mac
        com.github.githubclient com.torusknot.sourcetreenotmas com.danpristupov.fork com.fournova.tower3
        com.axosoft.gitkraken co.gitup.mac org.gnome.meld com.scootersoftware.beyondcompare
        com.docker.docker com.electron.dockerdesktop dev.kdrag0n.macvirt io.podmandesktop.podmandesktop io.rancherdesktop.app
        com.electron.kontena-lens app.freelens.freelens
        com.postmanlabs.mac com.usebruno.app com.insomnia.app io.hoppscotch.desktop com.luckymarmot.paw com.proxyman.nsproxy
        com.xk72.charles org.wireshark.wireshark org.zaproxy.zap com.mockoon.app
        com.tinyapp.tableplus com.tinyapp.dbngin org.jkiss.dbeaver.core.product com.sequel-ace.sequel-ace
        org.pgadmin.pgadmin4 com.mongodb.compass net.sourceforge.sqlitebrowser com.oracle.workbench.mysqlworkbench
        io.beekeeperstudio.desktop com.postgresapp.postgres2 de.beyondco.herd com.getflywheel.lightning.local de.appsolute.mamp
        com.electron.ollama ai.elementlabs.lmstudio com.kapeli.dashdoc com.lutzroeder.netron tonyapp.devutils com.devtoys
        com.google.chrome.for.testing com.microsoft.powershell org.python.idle org.python.pythonlauncher
        """),
        (.media, """
        com.apple.music com.apple.tv com.apple.podcasts com.apple.ibooksx com.apple.news com.apple.games com.apple.chess
        com.apple.quicktimeplayerx
        com.spotify.client com.tidal.desktop com.deezer.deezer-desktop tv.plex.plexamp ru.yandex.desktop.music
        com.netease.163music com.tencent.qqmusicmac com.foobar2000.mac org.musicbrainz.picard
        org.videolan.vlc com.colliderli.iina io.mpv com.firecore.infuse org.xbmc.kodi tv.jellyfin.player
        com.stremio.stremio io.freetubeapp.freetube com.amazon.aiv.aivapp com.charliemonroe.downie-4
        com.amazon.lassen net.kovidgoyal.calibre com.bilingify.readest com.yacreader.yacreader
        com.ranchero.netnewswire-evergreen com.reederapp.5.macos
        com.valvesoftware.steam com.epicgames.epicgameslauncher com.gog.galaxy net.battle.app com.mojang.minecraftlauncher
        org.prismlauncher.prismlauncher com.modrinth.theseus com.roblox.robloxplayer com.nvidia.gfnpc.mall
        com.moonlight-stream.moonlight com.libretro.retroarch org.openemu.openemu net.pcsx2.pcsx2 io.playcover.playcover
        """),
        (.utilities, """
        com.apple.calculator com.apple.passwords com.apple.systempreferences com.apple.appstore com.apple.activitymonitor
        com.apple.diskutility com.apple.shortcuts com.apple.automator com.apple.backup.launcher com.apple.terminal
        com.apple.screenshot.launcher com.apple.digitalcolormeter com.apple.colorsyncutility com.apple.image_capture
        com.apple.screencontinuity com.apple.helpviewer com.apple.console com.apple.systemprofiler com.apple.migrateassistant
        com.apple.bluetoothfileexchange com.apple.audio.audiomidisetup com.apple.grapher com.apple.scripteditor2
        com.apple.voiceoverutility com.apple.screensharing com.apple.exposelauncher com.apple.siri.launcher
        com.apple.printcenter com.apple.magnifier com.apple.airport.airportutility com.apple.apps.launcher
        com.1password.1password com.bitwarden.desktop org.keepassxc.keepassxc me.proton.pass.electron
        com.raycast.macos com.runningwithcrayons.alfred org.p0deje.maccy pl.maketheweb.cleanshotx cc.ffitch.shottr
        com.knollsoft.rectangle com.knollsoft.hookshot com.crowdcafe.windowmagnet com.manytricks.moom com.mrkai77.loop
        com.lwouis.alt-tab-macos com.ethanbills.dockdoor com.jordanbaird.ice com.dwarvesv.minimalbar
        com.hegenberg.bettertouchtool org.pqrs.karabiner-elements.settings org.hammerspoon.hammerspoon com.caldis.mos
        com.lujjjh.linearmouse com.pilotmoon.scroll-reverser com.nuebling.mac-mouse-fix com.logi.optionsplus
        com.elgato.streamdeck com.stairways.keyboardmaestro.editor com.noodlesoft.hazel com.pilotmoon.popclip
        com.electron.wispr-flow com.superduper.superwhisper com.setapp.desktopclient
        eu.exelban.stats pro.betterdisplay.betterdisplay me.guillaumeb.monitorcontrol fyi.lunar.lunar org.herf.flux
        com.apphousekitchen.aldente-pro com.if.amphetamine com.intelliscapesolutions.caffeine
        info.marcel-dierkes.keepingyouawake com.crystalidea.macsfancontrol com.rogueamoeba.soundsource
        net.freemacsoft.appcleaner com.alienator88.pearcleaner com.daisydiskapp.daisydiskstandalone com.titanium.onyx
        com.malwarebytes.mbam.frontend.application com.adguard.mac.adguard com.objective-see.lulu at.obdev.littlesnitch
        com.google.drivefs com.getdropbox.dropbox com.microsoft.onedrive com.microsoft.onedrive-mac mega.mac
        com.nextcloud.desktopclient org.cryptomator com.bombich.ccc org.localsend.localsendapp com.google.android.mtpviewer
        cx.c3.theunarchiver com.macpaw.site.theunarchiver com.aone.keka ch.sudo.cyberduck com.panic.transmit
        com.binarynights.forklift-4 org.m0k.transmission org.qbittorrent.qbittorrent io.balena.etcher
        com.nordvpn.macos ch.protonvpn.mac net.mullvad.vpn com.express.vpn com.surfshark.vpnclient.macos.direct
        io.tailscale.ipn.macsys io.tailscale.ipn.macos com.cloudflare.1dot1dot1dot1.macos org.openvpn.client.app
        net.tunnelblick.tunnelblick
        com.teamviewer.teamviewer com.philandro.anydesk com.carriez.rustdesk com.microsoft.rdc.macos com.utmapp.utm
        com.codeweavers.crossover
        """),
    ]
}
