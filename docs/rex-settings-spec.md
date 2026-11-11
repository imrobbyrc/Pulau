# Rex Beta settings: measured implementation specification

Measured before implementation from `reference-rex.png` (1536 × 1190, 2 pixels/point), not the older scaled side-by-side. Coordinates below are points relative to the outer window's top-left. PIL flat-color frequency, scanline transitions, and text-pixel bounds were used. Outer window: pixels (28,34)–(1508,1178), **740 × 572pt**; interior flat bounds are approximately (30,36)–(1506,1176), hence the apparent 738pt interior width. Rounding/antialiasing gives ±0.5pt bounds. The older comparison confirms structure only; it is not a reliable color/size source.

## Sidebar

- Column: 215pt including its 1pt boundary (214pt existing sidebar + 1pt canvas-colored separator). Background **#141A16**.
- Search: **(10,64,195,28)**; capsule radius **14**; fill **#222924**. Horizontal inner padding 10; magnifier 14; icon/text gap 9. Placeholder **#889288**, system 13pt regular. Its ink bounds are px y180–204 including descender; capital height approximately 19px / 2 = 9.5pt.
- Search bottom to selected row: **12**.
- Selected row: **(10,104,195,40)**; radius **8**; fill **#1D231F**. Horizontal padding 6. Selected icon tile **28 × 28** at (16,110); icon/title gap 8; title starts x52. Title 13pt semibold, **#C6D2C6**; ink y258–276 = 19px / 2 = 9.5pt (including raster edge). Subtitle 11pt regular, **#889288**, 2pt stack gap. Subtitle ink y292–310 (19px including descender; capital approximately 16px / 2 = 8pt).
- Normal row: **32pt** height/pitch; tile **20 × 20**, x16; title x44. 13pt regular, **#C6D2C6**. `Interface` ink px y370–389: 20px / 2 = 10pt capital/raster height. First normal tile y163; its row is y157–189, **13pt after selected row**. The reference inserts additional 13pt gaps between its category groups (Themes/Terminal and Remote Hosts/Developer); Pulau's four existing destinations remain one group.
- Normal icon corner radius approximately **5**, selected **7**; glyph inset approximately **3pt** normal / **4pt** selected. Tiles are full-color app-icon-like gradients with a fine highlight, NOT a 20pt line drawing on a faint 16%-tint square. There is no universal tile background: the reference notification tile ranges approximately **#FF9370 → #FF3822**, terminal is dark green, shortcuts gray, integrations charcoal with a multicolor glyph. Pulau retains its own island/robot/puzzle glyph identities with fully filled category-colored tiles, and uses the measured orange notification tile treatment.

## Content and chrome

- Canvas **#101612**. Detail starts x215. Cards start **x235**, right edge **x720**: left/right content margins **20**, width **485**. Card row text begins x245 (10pt inner inset). Group headings align with row text, not the card's outer edge.
- Navigation capsule: **(223,8,74,36)**, radius **18**; two 36.5pt buttons with a 1pt divider. Center separator height **20**. Fill varies slightly (native material), dominant **#2D3530**, lower **#2F3731**. Edge highlights range **#4B564F–#5A675E**, use a 0.5pt highlight stroke. Inactive chevrons/divider approximately **#626964**, enabled chevrons primary text; chevron font 14pt medium. Disable each unavailable direction independently without fading the entire capsule.
- Title starts x313 (16pt after capsule); 16pt bold system; **#DADBDA** (screenshot edge colors vary by 1). `Server` ink px y75–97 = 23px / 2 = 11.5pt capital/raster height.
- Header bottom y44; first content begins **y64**, a **20pt gap**. The first reference card has no group heading. Pulau's first group heading therefore starts at y64 and its card follows its 17pt line plus 10pt gap.
- Group header: 14pt semibold, **#C6D2C6**. `Tailscale` ink px y549–569 = 21px / 2 = 10.5pt. Reference header line approximately y254–271; following card y281. Inter-group spacing: **28pt** (excluding header line); adjacent unheaded cards gap **10pt**.
- Card fill **#171D19**, continuous radius **12**. No bright outer card border. Inner horizontal padding **10**. Compact single-line rows **39pt**; rows with supporting text **46pt**; identity/icon rows **56pt** with a **32pt** icon. Each separator is **1pt #2F3630**, inset 10 from the card edge. No extra 16pt outer padding inflating every row.
- Reference rectangles: first card (235,64,485,106); Remote Address (235,180,485,45); Tailscale card (235,281,485,272). Tailscale separators at y337,383,429,468,507. Compact rows have a 39pt pitch, descriptive rows 46pt pitch.
- Row label/action type: 13pt regular, **#C6D2C6**. `Serve over Tailscale` ink px y728–747 = 20px / 2 = 10pt. Footnote/supporting text: 12pt regular, **#889288**; full line including descenders approximately 21px / 2 = 10.5pt. External notes align x245 with row labels; first note 8pt below its card.
- Plain action pills: 24pt high, radius **12**, horizontal padding **10**, fill **#242B26**, system 13pt. Text input fill **#252B27**, stroke **#474E48**, radius approximately **6**. Destructive action fill **#322B26**, text **#C97A6F**.
- Toggle: **36 × 16pt**, radius **8**, on fill approximately **#A2C2A0** (native shaded pixels vary from #9BB899 to #A3C1A2). Thumb **21 × 13pt**, radius **6.5**, fill **#F1F6F1**, inset **1.5pt**, aligned to the appropriate end. No unrelated glass-white island toggle.
- Settings-only segmented choices use system 12pt regular/semibold text and a 24pt selected capsule; selected fill/stroke follow the measured navigation capsule. The reference does not show a segmented picker, so this is the corresponding palette/type treatment, not a directly measured Rex segmented control.

## Verified palette (8-bit screenshot RGB)

| Token | RGB / hex | Prior value verification |
|---|---|---|
| Canvas | 16,22,18 / #101612 | Existing rounded decimals were close; use exact /255 |
| Sidebar | 20,26,22 / #141A16 | Existing rounded decimals were close; use exact /255 |
| Card | 23,29,25 / #171D19 | Existing rounded decimals were close; use exact /255 |
| Search field | 34,41,36 / #222924 | Prior 31,38,33 was too dark |
| Selected row | 29,35,31 / #1D231F | Existing rounded decimals were close; use exact /255 |
| Hairline | 47,54,48 / #2F3630 | Prior approximately 33,41,36 was too dark |
| Action pill | 36,43,38 / #242B26 | Prior approximately 35,42,37 was slightly dark |
| Input field | 37,43,39 / #252B27 | Add distinct token, not search field |
| Primary | 198,210,198 / #C6D2C6 | Prior approximately 194,207,196 was too dark/cool |
| Secondary / placeholder | 136,146,136 / #889288 | Replace white-opacity approximations |
| Window title | 218,219,218 / #DADBDA | Replace white at 95% |
| Accent / toggle green | 162,194,160 / #A2C2A0 | Add settings-only token |
| Toggle thumb | 241,246,241 / #F1F6F1 | Add settings-only token |
| Danger text | 201,122,111 / #C97A6F | Add settings-only token |
| Danger surface | 50,43,38 / #322B26 | Add settings-only token |

Type sizes are font point sizes, not ink heights. AppKit calibration on this Mac: SF system cap heights at 11/12/13/14/16pt are 7.75/8.46/9.16/9.86/11.27pt before raster antialiasing. The existing settings type sizes are therefore retained; settings controls must NOT inherit JetBrains Mono or white/glass styling from island controls.

## Chrome safety and verification

Keep the SwiftUI scene `.windowStyle(.titleBar)`, root content **740 × 544**, total window **740 × 572**, and the **28pt** native strip. Paint the underlying titlebar/sidebar #141A16. Preserve the 0.5s full-size-content reassertion. The detail header uses real safe-area layout (`ignoresSafeArea` on the detail column), not `.offset`: with a full-size content view it occupies reference y8; if native chrome has not extended content, it remains below the titlebar rather than being clipped. Sidebar search remains 36pt below the normal content origin (28 + 36 = 64).

A source-derived standalone NSWindow/NSHostingView layout probe (no capture) verified the actual settings root's navigation rectangle **(223,8,74,36)** and first content rectangle **(235,64,485,100)** (100pt is the probe's placeholder height). A synthetic mouse-down/up at the header back button invoked its action **once**, proving the extended header is clickable, not merely visually displaced. Non-extended content keeps the header below native chrome. The plain AppKit probe uses a 32pt native bar, so its search y68 corresponds to target y64 with this application's existing 28pt strip; it is not evidence of the actual scene's overall window dimensions. No screenshots were taken.

Final automated gates: `swift build` succeeds; `swift test` executes **66 XCTest cases, 5 opt-in live tests skipped, zero failures**, plus **7 Swift Testing cases passed**. Existing warnings remain in PiPluginManager, PulauApp's deprecated screenshot hook, and SleepGuardTests; none originate in the changed settings file. No pixel-perfect rendered comparison is claimed; the user will review the finished window visually.
