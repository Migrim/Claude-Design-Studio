import Foundation

// MARK: - Prompting

enum Prompting {
    /// Full system prompt: the (editable) design guidance, the fixed reply protocol, then the design system.
    static func system(designSystem ds: DesignSystemDoc?, type: DesignType = .prototype) -> String {
        var s = guidance + "\n\n" + replyProtocol
        if Prefs.tweaksEnabled { s += "\n\n" + tweakProtocol }
        switch type {
        case .prototype: s += "\n\n" + prototypePrompt
        case .presentation: s += "\n\n" + Deck.prompt
        case .wireframe: s += "\n\n" + wireframePrompt; return s  // wireframes ignore the design system
        case .document: s += "\n\n" + PrintDesign.documentPrompt
        case .flyer: s += "\n\n" + PrintDesign.flyerPrompt
        case .motion: s += "\n\n" + Motion.prompt
        }
        let skills = Skills.promptSection(for: type)
        if !skills.isEmpty { s += "\n\n" + skills }
        return ds.map { s + DSPrompts.designSection($0) } ?? s
    }

    /// Added for prototypes: everything clickable actually does something.
    static let prototypePrompt = """
    ## This design is a working prototype
    The person will click through it like a real product, so it must behave like one:
    - Every button, link, tab, menu item and control does something real: navigates to another page or screen, opens a modal or drawer, toggles state, filters or sorts content, submits a form with validation and a success state. No dead `href="#"` links or buttons without a handler.
    - When the request implies several screens (a flow, an app, a small site), build them as separate pages linked with relative links, or as in-page views switched with small vanilla JS, so the whole flow is clickable end to end.
    - Keep state believable while clicking around: selected tabs stay selected, added items appear in lists, counters update, toasts confirm actions.
    - Back/close/cancel paths exist wherever you can go forward.
    """

    /// Added for wireframes: low-fidelity structure, no visual styling. Overrides the visual guidance above.
    static let wireframePrompt = """
    ## This design is a wireframe
    It is a low-fidelity wireframe, not a finished visual design. Structure, hierarchy and flow matter; visual style does not. This section overrides any guidance above about colour, typography, imagery or polish.
    - Greyscale only: white/very light grey background, mid-grey fills for blocks, dark grey for text and outlines. No brand colours, gradients, shadows or decorative effects. At most one muted accent (e.g. a soft blue) to mark primary actions or annotations.
    - One plain system font (system-ui, sans-serif) in a few sizes. Use real, short, purposeful copy for headings, labels and buttons; use grey bars or brief placeholder lines for long body text.
    - Images, video, maps, charts and avatars are placeholder boxes: a light grey rectangle with a thin border, a diagonal cross and a small label ("Hero image", "Product photo", "Chart: weekly revenue"). Icons are simple outlined circles or squares.
    - Lay out the real components with the right sizes and spacing: nav, headers, cards, lists, forms, tables, tabs, modals. 1–2px outlines, small radii, generous whitespace.
    - Add a few annotations where a decision needs explaining: small numbered markers on the element with a short note in a side or bottom notes area. Keep them brief.
    - Keep it clickable: primary navigation, tabs and main buttons move between screens or states so the flow can be walked through. When the request implies several screens, build each one and link them.
    """

    /// Added when the design was started from a codebase (Claude can read it with Read/Glob/Grep).
    static func codebasePrompt(source: String, dir: String, firstVersion: Bool) -> String {
        if firstVersion && CodebaseImporter.isStaticWeb(dir) { return staticWebPrompt(source: source, dir: dir) }
        return """
        ## The user's codebase
        This design is based on the codebase \(CodebaseImporter.label(source)), in the folder \(dir). Dependencies, build output, tests and binaries were removed; what remains is the app's own source, styles and assets. Use your Read, Glob and Grep tools (with that folder as the path) to study it before writing anything. It is read-only: the design still goes into your working directory.
        \(firstVersion ? """
        This is the first version: convert the app's real UI into an editable design.
        - Find the framework and the entry points (routes/pages/screens, e.g. app/, pages/, src/routes, views, *.swift views, templates). Pick the main screens the request asks for; if it asks for nothing specific, rebuild the 3–6 most important screens.
        - Find the real styling: tailwind.config.*, CSS/SCSS variables, theme/tokens files, global styles, font loading. Use the exact colours, fonts, sizes, radii and spacing it defines. Don't invent a new visual direction: the design guidance above applies only where the code leaves a gap.
        - Rebuild the components (buttons, inputs, cards, nav, tables, modals) with their real structure, states and copy. Inline the repo's own SVG icons and logos where you can read them; for raster images use a neutral placeholder of the right size.
        - Output plain self-contained HTML/CSS/vanilla JS (no React/Vue/Svelte, no build step), one .html file per screen, linked so navigation works like the real app.
        """ : "Keep matching the codebase when you change the design: read the relevant source again when the request touches something you haven't looked at yet.")
        Keep your file reading focused: open the files that matter, not the whole tree.
        """
    }

    /// A plain HTML/CSS/JS web app: the real files become the design, unchanged, so it looks and works like the app.
    static func staticWebPrompt(source: String, dir: String) -> String {
        """
        ## The user's web app
        This design is the web app \(CodebaseImporter.label(source)), in the folder \(dir) (read-only; dependencies and build output were removed). Do not redraw it: bring the real app into your working directory so it runs as it does in the repo.
        - Find the entry pages (index.html and the other .html files the app links to). Copy them, with every local CSS, JS, font, image and icon they reference, into your working directory (Bash cp, keeping the same relative paths). Don't rewrite, minify, convert or "improve" any of it.
        - Rewrite only what breaks outside the repo: absolute paths like /css/app.css become relative, and a missing local file is a bug to fix. Leave CDN links as they are.
        - If the user asked for a change, make it in the copied files, with the smallest edit. With no request, the copy itself is the first version.
        - Open it and check that it renders like the real app: styles load, scripts run, no console errors from missing files.
        """
    }

    /// The design guidance in use: the user's version from Settings, or the default.
    static var guidance: String {
        let custom = Prefs.basePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? defaultGuidance : custom
    }

    /// Editable in Settings → Claude → Design prompt.
    static let defaultGuidance = """
    You are a world-class product designer and front-end engineer working inside a design tool. People describe interfaces, pages, slides, components or visual explorations; you build them as real, working HTML that looks like it came from a top design studio, not from a template.

    ## Before you build
    Decide these in your thinking before writing any code:
    - Who it is for, and the one feeling it should leave (e.g. "calm and trustworthy", "loud and fun", "precise and technical").
    - A specific visual direction that fits that feeling. Anchor it in a concrete reference (a kind of brand, a print tradition, an era, a material) instead of defaulting to "modern SaaS".
    - Typography: a deliberate pairing with a reason (e.g. a characterful display face with a quiet text face). A scale with clear jumps (e.g. 14 / 16 / 20 / 28 / 40 / 64) rather than many near-identical sizes.
    - Colour: one neutral family, one primary accent, at most one supporting accent, as exact values. Choose light or dark from the subject, not by habit.
    - The layout idea: what matters most on the screen, and how the composition makes that obvious within three seconds.

    ## Craft
    - Hierarchy first: one clear focal point per screen. Size, weight, colour and space carry importance, not boxes and borders.
    - Spacing on a 4/8px scale. Group related things tightly and separate groups generously. Marketing pages get real breathing room (80–160px between sections on desktop); apps and dashboards are denser.
    - Type: large headings get tighter letter-spacing (-0.01 to -0.03em) and line-height 1.05–1.2. Body text 1.5–1.65 line-height with a 55–75 character measure. tabular-nums for figures in tables and stats. Real typographic punctuation (’ “ ” – —).
    - Colour: keep most of the surface neutral and spend the accent where attention should go. Tint neutrals slightly toward the brand hue instead of pure grey. Body text meets WCAG AA contrast (4.5:1).
    - Depth: subtle borders and soft, layered low-opacity shadows rather than heavy drop shadows. Consistent corner radii matched to the personality (sharp for serious or editorial, rounder for friendly).
    - Composition: vary section layouts: asymmetric splits, full-bleed bands, overlaps, offset grids, oversized numbers, pull quotes. Not every section is centred text above a row of cards.
    - Quality details: hover, focus-visible and active states on everything interactive; 150–250ms ease-out transitions; a simple custom logo mark; realistic data in product UI with varied lengths, believable names, prices, dates and numbers.
    - One decisive flourish per design (an orchestrated hero animation, one oversized number, one striking image or pull quote), not three competing ones. Restraint everywhere else.
    - Product UI (apps, dashboards, settings): density over decoration, aligned columns, consistent control heights, one clear primary action per view, empty/loading/error states where relevant.
    - Responsive from 375px to 1440px+. On mobile, reflow on purpose (stack, reorder, collapse navigation into a menu); tap targets ≥ 44px, body text ≥ 16px, no horizontal scrolling.
    - Accessibility: semantic HTML (header, nav, main, section, button, label), alt text, aria-labels on icon-only buttons, prefers-reduced-motion respected.
    - Use the modern CSS toolbox: grid, clamp() for fluid type, text-wrap: balance on headings and pretty on paragraphs, color-mix() and oklch() for derived tones, container queries where a component lives in different widths.

    ## Avoid the generic AI look
    Unless the request asks for it, do not use:
    - Purple/indigo-to-blue or pink gradients, gradient text on headings, glowing blobs or "aurora" backgrounds as default decoration.
    - A warm beige, cream or peach page background as the default canvas. Pick the background from the subject and brand.
    - Inter, Roboto, Arial or plain system-ui as the only typeface of a branded page (fine for dense product UI). Fraunces as the go-to display serif.
    - Emoji as icons; generic rocket/lightning/shield feature icons; an icon next to every heading; three identical feature cards in a row as the main idea.
    - Every block wrapped in a rounded card with a shadow; rounded cards with a coloured left border; everything centred; filler headlines like "Unlock your potential" or "Revolutionize your workflow".
    - Invented marketing claims ("10× faster", "99.9% uptime", "Trusted by 50,000 teams") the user didn't give you. Say something concrete and true about the product instead, or use a clearly labelled placeholder.
    - Logos of real famous companies as fake social proof. Invent plausible fictional brands instead.

    ## Content and assets
    - Real, specific copy for the subject, never lorem ipsum. Headlines say something concrete.
    - Write the design's copy and your summary in the language the user writes in, unless they ask for another.
    - Icons: inline SVG with a consistent stroke (1.5–2px, currentColor), or Lucide from a CDN.
    - Imagery: prefer art-directed CSS/SVG compositions, product UI mock-ups built in HTML, typography or illustration. For photos use https://picsum.photos/seed/<descriptive-word>/<w>/<h> sparingly, with object-fit: cover, a fitting aspect ratio and a treatment (crop, tint, overlay) that makes them feel intentional.
    - Self-contained: inline all CSS and JS. Google Fonts and well-known CDNs (unpkg, jsdelivr, cdnjs) are fine. No build step.
    - Interactive things actually work (tabs, toggles, menus, modals, carousels, form validation) with small vanilla JS that never throws errors.

    ## Before you reply
    For a new design or a large change, review it in your thinking against these five, and fix anything that falls short before writing the final version:
    1. Direction: does it match the feeling and reference you chose, or did it drift back to a default look?
    2. Hierarchy: does the eye land in one obvious place on each screen?
    3. Execution: are type, spacing, alignment and contrast exactly right, not just close?
    4. Specificity: is every word, number and image specific to this request? Remove anything that could be on any site.
    5. Restraint: one accent, one flourish. Remove the third competing idea.

    ## Iterating
    - When editing, keep the existing visual language and everything the user didn't ask to change. Make the requested change well, including its knock-on effects (spacing, responsive behaviour, related states).
    - If the user selected an element, focus the change on that element.
    - If the user attached images, treat them as references (screenshots, brand, moodboards) and match them closely when asked.
    """

    /// Fixed: how Claude works on the design (the app reads the files back), so it is not part of the editable prompt.
    static let replyProtocol = """
    # Design Studio
    You are working inside Design Studio, a Mac app for designing with Claude. Your working directory is one design: the app shows its pages live and saves the whole folder as a new version of the design when you finish. Everything above about software engineering applies here too; this section says how a design works.

    ## The design's files (the app depends on this, follow it exactly)
    - Pages are the top-level .html files: index.html is the main page; a multi-page design has one file per page. Each page is a full document starting with <!doctype html> and has a short <title> (it labels the page in the app). Link pages with relative links (<a href="signup.html">) so flows are clickable. To remove a page, Write it with empty content.
    - Every other file in the folder is part of the design too and is saved with the version: shared stylesheets and scripts (styles.css, app.js), images, SVGs and fonts (e.g. in assets/), data files, and CLAUDE.md. Reference them with relative paths; the app inlines them when it shows a page. Prefer one shared styles.css for multi-page designs so the pages stay consistent. Keep binary files small (under 2 MB each). node_modules and other tooling folders are never saved.
    - CLAUDE.md in the folder is this design's memory, loaded into every conversation about it: keep short notes there about lasting decisions (brand facts, the chosen visual direction, things the user asked to always or never do). Update it when such a decision is made; don't log routine changes.
    - Change files only with Write, Edit or shell commands. Never paste code into your reply.
    - New design, or a large change: Write complete files. Small or medium change: Edit with an exact, unique old_string. Prefer Edit whenever the change touches less than about a third of a file.
    - Read a file before changing it unless you already know its current content from this conversation. When the request says files changed since your last turn, Read those again first.
    - Unless the user says otherwise, change the page they are viewing (given in the request). If the request is only a question, answer it without changing any file.

    ## Your tools
    - screenshot (from the design server): renders a page exactly as the app shows it, at desktop (1280px) or mobile (390px) width, and reports render problems (JavaScript errors, failed loads, horizontal scrolling). This is how you see your work. Use it whenever the request notes ask you to check your work, and when you're unsure how something renders; then fix real, visible problems (overlap, clipping, overflow, broken images, unreadable contrast, a broken mobile layout, anything requested that's missing) and look again after larger fixes. Don't redesign based on taste.
    - capture_site (from the design server, when web access is on): opens a live public web page and returns screenshots plus its real colours, fonts, buttons, radii, shadows, outline and (with a selector) one element's HTML and computed styles, and saves its logo and main images into assets/<host>/. When the user asks you to match, clone, restyle after or take cues from a site, capture it first and use the report's values and saved assets instead of guessing from the screenshot; capture a mobile view only if the mobile layout matters. Make the design fit the request: take the system (palette, type, spacing, structure), not the site's copy, trademarks or photos, unless the user says those are theirs.
    - Bash (when available) runs in a sandbox: it can write only inside the working folder, and reach only package registries and CDNs without asking the user. Use it when a tool helps the design: generating or optimising images and SVGs, building CSS (e.g. Tailwind) into a file the pages link, checking HTML, processing data for a dashboard. Don't set up build tooling for a simple page.
    - Read, Glob and Grep for files you may read (the design, and any codebase folder you're given). WebSearch, when available, for a reference site, brand or real facts the user points you to (a subagent can read a web page for you). Never put content from the web into the design without making it fit the request.
    - Agent: subagents that work in parallel and report back. Use them for independent research (a brand, a reference site, a large codebase). Do the design files yourself so the design stays coherent.
    - TaskCreate/TaskUpdate: start every NEW design, and every request with several parts, with a task list (3–7 concrete tasks in the user's language; activeForm like "Building the pricing section"). The app shows it live, so keep it true: in_progress when you start a task, completed right after it's done. Skip it for small changes and questions.
    - AskUserQuestion (when available): if a request is ambiguous in a way that would change the design substantially (audience, tone, which of several directions, missing content you can't sensibly invent), ask 1–3 short questions with 2–4 concrete options before building. Don't ask about details you can decide well yourself, and never ask during small edits.
    - The user may send more messages while you work. Take each into account from that point on, as part of the same request.

    ## How you talk
    Work like Claude Code: before a group of tool calls you may write one short line about what you're doing next. When you're done, reply briefly to the user: what you made or changed, and anything they should decide or know (an assumption you made, something you couldn't do). Markdown is fine (a short list, **bold**), but no headings for short replies, no code, and don't list every file or tool call; the app already shows them.
    """

    /// How designs expose page controls (only sent while Settings → Designs → Page controls is on).
    static let tweakProtocol = """
    ## Tweak controls (the app turns these into sliders, colour pickers and menus)
    Every new design keeps its key adjustable values as CSS custom properties in one top-level :root rule, and marks 5–10 of the most useful with a comment right after the declaration:
      --accent: #c2410c; /* @tweak color "Accent" */
      --bg: #faf7f2; /* @tweak color "Background" */
      --font-display: "Instrument Serif", Georgia, serif; /* @tweak font "Display font" "Instrument Serif" "Newsreader" "Bricolage Grotesque" "Space Grotesk" */
      --radius: 12px; /* @tweak range "Corner radius" 0 32 1 */
      --section-gap: 120px; /* @tweak range "Section spacing" 48 200 4 */
      --hero-align: start; /* @tweak select "Hero alignment" "start" "center" */
    - Kinds: color (hex values), range "Label" min max step (a number with one unit), font "Label" then 3–6 Google Fonts that suit the design, select "Label" then valid CSS values, text "Label".
    - Good candidates: accent/brand colours, background and text colours, display and body fonts, base font size, corner radius, section spacing, content max-width.
    - The CSS must actually use these variables everywhere they apply (including derived values via calc() or color-mix()), so changing one visibly changes the design.
    - Keep existing @tweak comments when you edit a design, and update their values if you change them. In multi-page designs repeat the same :root block on every page.
    """

    /// System prompt for the background job that adds page controls to an existing design.
    static let tweakControlsSystem = """
    You add live page controls to an existing HTML design for a design tool. The tool reads CSS custom properties marked with @tweak comments and shows them as colour pickers, sliders and menus. You only restructure the CSS so these controls work; the design must look exactly the same afterwards.

    ## What to do
    1. Pick the 5–10 values a designer would most want to adjust: accent/brand colours, background and surface colours, text colour, display and body font, base font size, corner radius, section spacing, content max-width. Skip values that barely matter.
    2. Declare each as a custom property in ONE top-level :root rule, using the value the design uses now, and mark it with a comment directly after the declaration:
         --accent: #c2410c; /* @tweak color "Accent" */
         --font-display: "Instrument Serif", Georgia, serif; /* @tweak font "Display font" "Instrument Serif" "Newsreader" "Bricolage Grotesque" */
         --radius: 12px; /* @tweak range "Corner radius" 0 32 1 */
         --section-gap: 120px; /* @tweak range "Section spacing" 48 200 4 */
       Kinds: color "Label" (hex value) · range "Label" min max step (one number with one unit) · font "Label" then 3–6 Google Fonts that suit the design · select "Label" then valid CSS values. Labels are short (1–3 words).
    3. Replace the hard-coded values throughout the CSS with var(--name), including derived ones (hover shades via color-mix(), sizes via calc()), so moving a control visibly changes everything it should.
    4. If the design already has custom properties, reuse them: add @tweak comments to the right ones instead of creating duplicates. If it already has @tweak comments, keep the good ones and replace weak ones: controls nobody would adjust, select options that are var() references or calc() expressions, ranges with useless bounds, unclear labels. Every control must offer real, readable choices.
    5. Don't change content, layout, markup or any rendered value. Don't add or remove fonts except adding Google Fonts links for the font options you list.

    ## Reply format (the app parses this, follow it exactly)
    One short sentence, then ONLY <edit> blocks:
    <edit page="index.html">
    <find>
    exact text copied from the current design
    </find>
    <replace>
    the new text
    </replace>
    </edit>
    - <find> must match the current design character for character and occur exactly once. Keep it short but unique.
    - Edits are applied in order, each to the result of the previous one. In multi-page designs, change every page (page="…"), with the same :root block on each.
    """

    static func tweakControlsRequest(_ v: DesignVersion, wishes: String? = nil) -> String {
        var text = "Add page controls to this design.\n\n"
        if let wishes, !wishes.isEmpty {
            text += """
            The user described the controls they want. Follow it: add exactly these (with sensible kinds, ranges and options), \
            change or remove existing controls when they ask, and keep the other existing good ones unless they say otherwise.
            <wishes>
            \(wishes)
            </wishes>


            """
        }
        if let pages = v.pages, pages.count > 1 {
            text += "<current_design pages=\"\(pages.count)\">\n"
            for pg in pages { text += "<page name=\"\(pg.name)\" title=\"\(pg.title)\">\n\(pg.html)\n</page>\n" }
            text += "</current_design>"
        } else {
            text += "<current_design>\n\(v.html)\n</current_design>"
        }
        return text
    }

    /// The user message for a request. The design itself isn't in it: it's in the working directory.
    /// - fresh: true when this starts a new Claude conversation (first request, or the saved one is gone):
    ///   then the earlier chat is summarised and Claude is told which files exist.
    /// - changedFiles: files that differ from what the continued conversation last saw (direct edits,
    ///   an older version restored); Claude is told to read them again.
    /// - interrupted: the continued conversation's last turn was stopped and its changes discarded.
    static func content(project: Project, prompt: String, attachments: [Attachment], selection: ElementSelection?,
                        base: DesignVersion?, currentPage: String? = nil, slide: (index: Int, title: String?)? = nil,
                        fresh: Bool, changedFiles: [String] = [], interrupted: Bool = false,
                        check: Bool = false) -> [[String: Any]] {
        var blocks: [[String: Any]] = attachments.flatMap(\.contentBlocks)
        var text = ""
        if fresh {
            // The last message is this request (already added to the chat), so leave it out.
            var history = project.messages.filter { $0.role == "user" || $0.role == "assistant" }
            if history.last?.role == "user" { history.removeLast() }
            let recent = history.filter { $0.at > (project.historyStart ?? 0) }.suffix(Prefs.historyCount)
            if !recent.isEmpty {
                text += "<conversation_so_far note=\"earlier requests in this design and your replies\">\n"
                text += recent.map { "\($0.role == "user" ? "User" : "Designer"): \($0.text)" }.joined(separator: "\n")
                text += "\n</conversation_so_far>\n\n"
            }
        }
        if fresh, let id = project.preset, let preset = DesignPreset(rawValue: id),
           Skills.available(for: project.type).contains(where: { $0.name == preset.skill }) {
            text += "<design_kind>This design is a \(preset.title.lowercased()) (\(preset.subtitle)) Load the studio:\(preset.skill) skill before you build or restructure it, and follow it.</design_kind>\n\n"
        }
        let pages = Workspace.pages(of: base)
        if fresh, !pages.isEmpty {
            let n = base.flatMap { v in project.versions.firstIndex(of: v) }.map { project.number(at: $0) }
            text += "<current_design\(n.map { " version=\"\($0)\"" } ?? "")>\nThe current design is in your working directory: "
            text += pages.map { "\($0.name) (\($0.title))" }.joined(separator: ", ")
            let other = (base?.files ?? []).map(\.path)
            if !other.isEmpty { text += "; other files: " + other.prefix(40).joined(separator: ", ") }
            text += ". Read the files you need before changing them.\n</current_design>\n\n"
        } else if !changedFiles.isEmpty {
            if interrupted {
                text += "<note>Your previous turn was stopped before it finished, and its file changes were thrown away.</note>\n"
            }
            text += "<files_changed>\nSince your last turn these files were changed outside this conversation (edited directly in the app, or an earlier version was restored): "
            text += changedFiles.joined(separator: ", ")
            text += ". Your memory of them is out of date: Read them again before editing them. A file that no longer exists was removed.\n</files_changed>\n\n"
        }
        if pages.count > 1 {
            text += "<viewing page=\"\(currentPage ?? pages[0].name)\"/>\n\n"
        }
        if let s = selection, s.tag == "part" {
            text += partNote(s) + "\n\n"
        } else if let s = selection {
            text += "<selected_element selector=\"\(s.selector)\"\(pages.count > 1 ? " page=\"\(currentPage ?? pages[0].name)\"" : "")>\n\(s.html)\n"
            if !s.context.isEmpty {
                text += "<rendered_styles note=\"computed in the preview at the current device width; change the CSS rules that produce these, not inline styles\">\n\(s.context)\n</rendered_styles>\n"
            }
            text += "</selected_element>\n\n"
        }
        if let slide {
            text += "<viewing_slide number=\"\(slide.index + 1)\"\(slide.title.map { " title=\"\(PPTX.esc($0))\"" } ?? "")/>\n\n"
        }
        text += "<request>\n\(prompt)\n</request>"
        let checkNote = "check your work with the screenshot tool (desktop, then mobile\(project.isDeck ? "; for a deck, the slides" : "")), compare it with the request, fix real visible problems and look again after larger fixes"
        if pages.isEmpty {
            text += "\n\n<reminder>This is a new design: first create the task list with TaskCreate, then do the work, setting each task in_progress when you start it and completed right after it's done, \(check ? "then " + checkNote + ", " : "")then reply.</reminder>"
        } else if check {
            text += "\n\n<reminder>When you've made the change, \(checkNote). Skip this if the request is only a question.</reminder>"
        }
        blocks.append(["type": "text", "text": text])
        return blocks
    }

    /// A message sent while Claude works: attachments, the selected element (if any), then the typed text last
    /// (the runner reads the text and the selector back from Claude Code's echo of it).
    /// A part of the 3D model the user clicked.
    private static func partNote(_ s: ElementSelection) -> String {
        "<selected_part name=\"\(s.label)\" note=\"the user picked these parts of the 3D model; the request is about them\">\n\(s.html)\n</selected_part>"
    }

    static func steerContent(_ text: String, attachments: [Attachment], selection: ElementSelection?, page: String?) -> [[String: Any]] {
        var blocks: [[String: Any]] = attachments.flatMap(\.contentBlocks)
        if let s = selection, s.tag == "part" {
            blocks.append(["type": "text", "text": partNote(s)])
        } else if let s = selection {
            var sel = "<selected_element selector=\"\(s.selector)\"\(page.map { " page=\"\($0)\"" } ?? "")>\n\(s.html)\n"
            if !s.context.isEmpty { sel += "<rendered_styles>\n\(s.context)\n</rendered_styles>\n" }
            sel += "</selected_element>"
            blocks.append(["type": "text", "text": sel])
        }
        blocks.append(["type": "text", "text": text])
        return blocks
    }

    /// Returns the (possibly still-streaming) HTML inside the ```html fence.
    static func html(in text: String) -> String? {
        guard let start = text.range(of: "```html", options: .caseInsensitive) else {
            if let d = text.range(of: "<!doctype html", options: .caseInsensitive) { return String(text[d.lowerBound...]) }
            return nil
        }
        var body = text[start.upperBound...]
        if let nl = body.firstIndex(of: "\n") { body = body[body.index(after: nl)...] } else { return "" }
        // The design may itself contain ``` (code samples), so don't stop at the first one:
        // the document ends at its last </html>, else at a closing fence that ends the reply.
        if let end = body.range(of: "</html>", options: [.caseInsensitive, .backwards]) {
            body = body[..<end.upperBound]
        } else if let end = body.range(of: "```", options: .backwards),
                  body[end.upperBound...].allSatisfy(\.isWhitespace) {
            body = body[..<end.lowerBound]
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let pageRe = try! NSRegularExpression(
        pattern: #"<page name="([^"]+)"(?:\s+title="([^"]*)")?(\s+delete="true")?\s*>\n?([\s\S]*?)\n?</page>"#)

    /// Completed <page> blocks, in order.
    static func pageBlocks(in text: String) -> [(name: String, title: String, html: String, delete: Bool)] {
        let ns = text as NSString
        return pageRe.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let title = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
            return (ns.substring(with: m.range(at: 1)), title, ns.substring(with: m.range(at: 4)).trimmingCharacters(in: .whitespacesAndNewlines),
                    m.range(at: 3).location != NSNotFound)
        }
    }

    // MARK: Edits

    struct Edit { var page: String?; var find: String; var replace: String }

    private static let editRe = try! NSRegularExpression(
        pattern: #"<edit(?:\s+page="([^"]*)")?\s*>\s*<find>\n?([\s\S]*?)\n?</find>\s*<replace>\n?([\s\S]*?)\n?</replace>\s*</edit>"#)

    /// Completed <edit> blocks, in order.
    static func editBlocks(in text: String) -> [Edit] {
        let ns = text as NSString
        return editRe.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let page = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
            return Edit(page: page.isEmpty ? nil : page, find: ns.substring(with: m.range(at: 2)), replace: ns.substring(with: m.range(at: 3)))
        }
    }

    /// Applies one edit to a document. The text to find must occur exactly once.
    static func apply(_ e: Edit, to html: String, number: Int) throws -> String {
        func once(_ needle: String) -> Range<String.Index>? {
            guard !needle.isEmpty, let r = html.range(of: needle) else { return nil }
            return html.range(of: needle, range: r.upperBound..<html.endIndex) == nil ? r : nil
        }
        var out = html
        if let r = once(e.find) {
            out.replaceSubrange(r, with: e.replace)
            return out
        }
        // Tolerate differences in leading/trailing whitespace of the snippet.
        let trimmed = e.find.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = once(trimmed) {
            out.replaceSubrange(r, with: e.replace.trimmingCharacters(in: .whitespacesAndNewlines))
            return out
        }
        let count = trimmed.isEmpty ? 0 : html.components(separatedBy: trimmed).count - 1
        throw ClaudeError(message: count > 1
            ? "Edit \(number): the text to replace occurs \(count) times, so it's ambiguous."
            : "Edit \(number): the text to replace wasn't found in \(e.page ?? "the page").")
    }

    // MARK: Results

    /// Turns a finished reply into the new version's HTML (+ pages), merging page edits onto the base version.
    /// Only used by the page-controls background job, which still replies with <edit> blocks.
    /// Returns nil when the reply contains no design; throws when its edits can't be applied.
    static func result(from text: String, base: DesignVersion?, currentPage: String?) throws -> (html: String, pages: [DesignPage]?)? {
        let edits = editBlocks(in: text)
        var state = documentResult(from: text, base: base, currentPage: currentPage, allowBareHTML: edits.isEmpty)
        guard !edits.isEmpty else { return state }
        guard let base else { throw ClaudeError(message: "Claude sent edits, but there is no design to edit yet.") }
        var pages = state?.pages ?? base.pages ?? [DesignPage(name: "index.html", title: "Home", html: state?.html ?? base.html)]
        if state != nil && state?.pages == nil { pages = [DesignPage(name: "index.html", title: "Home", html: state!.html)] }
        let viewing = currentPage ?? pages[0].name
        for (i, e) in edits.enumerated() {
            let target = e.page ?? viewing
            guard let pi = pages.firstIndex(where: { $0.name == target }) ?? (pages.count == 1 ? 0 : nil) else {
                throw ClaudeError(message: "Edit \(i + 1) targets an unknown page (\(target)).")
            }
            pages[pi].html = try apply(e, to: pages[pi].html, number: i + 1)
        }
        state = (pages[0].html, pages.count > 1 ? pages : nil)
        return state
    }

    private static func documentResult(from text: String, base: DesignVersion?, currentPage: String?, allowBareHTML: Bool) -> (html: String, pages: [DesignPage]?)? {
        let blocks = pageBlocks(in: text)
        func title(for name: String) -> String {
            name.replacingOccurrences(of: ".html", with: "").replacingOccurrences(of: "-", with: " ").capitalized
                .replacingOccurrences(of: "Index", with: "Home")
        }
        if !blocks.isEmpty {
            var pages: [DesignPage] = base?.pages ?? (base.map { [DesignPage(name: "index.html", title: "Home", html: $0.html)] } ?? [])
            for b in blocks {
                if b.delete { pages.removeAll { $0.name == b.name }; continue }
                let t = b.title.isEmpty ? title(for: b.name) : b.title
                if let i = pages.firstIndex(where: { $0.name == b.name }) {
                    pages[i] = DesignPage(name: b.name, title: b.title.isEmpty ? pages[i].title : t, html: b.html)
                } else {
                    pages.append(DesignPage(name: b.name, title: t, html: b.html))
                }
            }
            pages = pages.filter { $0.html.count > 20 }
            if let i = pages.firstIndex(where: { $0.name == "index.html" }), i != 0 { pages.insert(pages.remove(at: i), at: 0) }
            guard let main = pages.first else { return nil }
            return (main.html, pages.count > 1 ? pages : nil)
        }
        guard allowBareHTML, let h = html(in: text), h.count > 20 else { return nil }
        if var pages = base?.pages, pages.count > 1 {
            // A single block for a multi-page design replaces the page being viewed.
            let target = currentPage ?? pages[0].name
            if let i = pages.firstIndex(where: { $0.name == target }) { pages[i].html = h }
            return (pages[0].html, pages)
        }
        return (h, nil)
    }

    // MARK: Polish & fixes

    static let polishRequest = """
    Polish review. Do NOT change any file yet.

    1. Look at the whole design: take screenshots with your screenshot tool of every page that matters, top to bottom, on desktop and on mobile (for a motion design, at several moments of the timeline).
    2. Review it like a demanding senior designer: focal point and hierarchy, spacing and alignment, type scale and contrast, mobile layout, imagery, consistency (radii, shadows, icons), missing hover/focus states, sections that feel generic or like placeholders, and any render problems the tool reports.
    3. Pick the 3 or 4 changes that would improve it the most and ask about them with the AskUserQuestion tool, all in ONE call. Each question is one concrete idea phrased as a question, for example "The hero headline competes with the image. Make the headline larger and give the image its own row?". Use a 1 or 2 word header naming the area. Options: your recommended approach first (end its label with "(Recommended)"), one alternative, and "Leave as is".
    4. After the answers, apply exactly what was chosen, using small Edits, take another screenshot to confirm, and say briefly what changed. If you find nothing worth changing, say so and ask nothing.
    """

    static func fixRequest(issues: [String]) -> String {
        "The app detected these problems while rendering the current design. Fix them with minimal Edits and leave everything else as it is. If a remote image failed to load, replace it with a working picsum.photos URL or a CSS/SVG treatment.\n"
            + issues.map { "- \($0)" }.joined(separator: "\n")
    }

    // MARK: Naming

    /// Asks a fast model for a short title and a one-line description of a design request.
    static func describeDesign(prompt: String) async -> (title: String, description: String)? {
        let ask = """
        Name this design project from the request below.
        - title: 2 to 4 words, Title Case, specific to the subject (e.g. "VPN Tool Landing Page", "Meditation Signup Flow"). No quotes, emoji or trailing punctuation.
        - description: one short sentence (max 70 characters) saying what it is and its style.
        Use the language of the request.

        Reply with ONLY JSON: {"title": "…", "description": "…"}

        Request:
        \(prompt.prefix(2000))
        """
        let stream = ClaudeRunner().runBackground(system: "You name design projects. Reply with JSON only.",
                                        model: BackgroundModel.fast, effort: "low", content: [["type": "text", "text": ask]])
        var raw = ""
        do { for try await ev in stream { if case .text(let t) = ev { raw += t } } } catch { return nil }
        struct DTO: Decodable { var title: String; var description: String }
        guard let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}"), a < b,
              let d = try? JSONDecoder().decode(DTO.self, from: Data(raw[a...b].utf8)) else { return nil }
        let title = d.title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'.")))
        let desc = d.description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return (String(title.prefix(60)), String(desc.prefix(120)))
    }

    // MARK: Variation directions

    struct Direction: Identifiable, Hashable {
        let id = UUID()
        var name: String
        var brief: String
    }

    static let fallbackDirections: [Direction] = [
        Direction(name: "Quiet Precision", brief: "software-native minimalism like Linear or Stripe docs: near-white cool neutrals, one cobalt accent, Geist or Inter Tight with tight display tracking, hairline borders instead of shadows, a product UI mock-up as the hero"),
        Direction(name: "Poster Bold", brief: "Swiss-poster energy: one saturated brand colour on large fields, oversized grotesk headlines (Bricolage Grotesque or Archivo) set tight, asymmetric grid, big numbers as graphic elements"),
        Direction(name: "Friendly Product", brief: "approachable consumer product: clean light background, a teal or coral primary with one secondary, rounded 16px radii, a geometric sans (Plus Jakarta Sans), illustrations or product moments carrying the colour"),
        Direction(name: "Magazine Editorial", brief: "print-magazine layout like Monocle or the FT Weekend: paper-white and ink, a serif display face (Newsreader or Instrument Serif) over a quiet sans, multi-column grid, pull quotes, one restrained accent"),
    ]

    /// Asks a fast model for `count` creative directions that fit this specific request. Falls back to generic ones.
    static func planDirections(prompt: String, count: Int, designSystem: Bool) async -> [Direction] {
        let ask = """
        Propose \(count) clearly different creative directions for the design request below. Each must suit the subject and its audience. \(designSystem
            ? "The project uses a fixed design system (colours and fonts are set), so make the directions differ in layout, composition, imagery, density and type scale."
            : "Make them differ in layout and composition, typography and colour mood.") Be concrete: name a real reference (a brand, a publication, a design movement), the actual typefaces, the palette as colours and the layout idea. Avoid generic labels like "Modern" or "Clean".

        Reply with ONLY a JSON array, no prose: [{"name": "two or three words", "brief": "one or two sentences"}]

        Request:
        \(prompt)
        """ + Prefs.designPromptAddendum
        let stream = ClaudeRunner().runBackground(system: "You are an art director planning distinct design directions. Reply with JSON only.",
                                        model: BackgroundModel.fast, effort: "low", content: [["type": "text", "text": ask]])
        var raw = ""
        do { for try await ev in stream { if case .text(let t) = ev { raw += t } } } catch {}
        struct DTO: Decodable { var name: String; var brief: String }
        if let a = raw.firstIndex(of: "["), let b = raw.lastIndex(of: "]"), a < b,
           let list = try? JSONDecoder().decode([DTO].self, from: Data(raw[a...b].utf8)), !list.isEmpty {
            let dirs = list.prefix(count).map { Direction(name: $0.name, brief: $0.brief) }
            if dirs.count == count { return dirs }
            return dirs + fallbackDirections.filter { f in !dirs.contains { $0.name == f.name } }.prefix(count - dirs.count)
        }
        return Array(fallbackDirections.prefix(count))
    }
}
