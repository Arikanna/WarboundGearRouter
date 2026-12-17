-- WBGR release highlights: opened from About; may be restored only when the
-- user enables Return to the Last Page Viewed. Never shown unsolicited.
-- Separate presentation-only module; no changes to routing logic.

function WGRCreateWhatsNewPanel(aboutPage, aboutDescription, openGearFinder, openInterfaceSettings, openRoster)
    local panel = CreateFrame("Frame", nil, aboutPage)
    panel:SetPoint("TOPLEFT", aboutDescription, "BOTTOMLEFT", 0, -58)
    panel:SetPoint("BOTTOMRIGHT", aboutPage, "BOTTOMRIGHT", -20, 14)
    panel:Hide()

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, 0)
    scroll:SetPoint("BOTTOMRIGHT", -28, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1100, 910)
    scroll:SetScrollChild(content)
    scroll:HookScript("OnSizeChanged", function(self, width)
        content:SetWidth(math.max(1, width - 8))
    end)

    local y = -4

    -- Match the tighter visual rhythm used by About > Help & FAQ.  Text blocks
    -- measure their real wrapped height instead of reserving fixed-height boxes,
    -- which avoids invisible whitespace when copy wraps to fewer lines.
    local function AddMeasuredText(text, style, color, minHeight)
        local line = content:CreateFontString(nil, "OVERLAY", style or "GameFontHighlight")
        line:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y)
        line:SetPoint("RIGHT", content, "RIGHT", -10, 0)
        line:SetJustifyH("LEFT")
        line:SetJustifyV("TOP")
        line:SetWordWrap(true)
        line:SetNonSpaceWrap(false)
        line:SetText(text)
        if color then line:SetTextColor(unpack(color)) end

        local height = math.max(
            minHeight or 18,
            math.ceil(line:GetStringHeight() or 0)
        )
        line:SetHeight(height)
        y = y - height
        return line, height
    end

    local function AddSection(title, body)
        AddMeasuredText(title, "GameFontNormalLarge", nil, 18)
        y = y - 7
        AddMeasuredText(body, "GameFontHighlight", nil, 18)
    end

    local function FinishSection()
        y = y - 20
    end

    local function NavButton(label, action)
        y = y - 8
        local button = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
        button:SetSize(188, 23)
        button:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y)
        button:SetText(label)
        button:SetScript("OnClick", action)
        y = y - 23 - 16
    end

    AddMeasuredText("What's New in Warbound Gear Router", "GameFontNormalLarge", nil, 18)
    y = y - 7
    AddMeasuredText("Explore recent major features and important changes.", "GameFontHighlightSmall", nil, 14)
    y = y - 20

    AddSection("1. Cross-Realm Routing",
        "WBGR can now route gear between characters on different realms. Warbound gear can be mailed cross-realm. Regular Bind-on-Equip (BoE) gear cannot, so WBGR directs off-realm BoE gear to the Warband Bank. " ..
        "Realm labels only appear for characters on another realm.")
    NavButton("Open Roster", function()
        if openRoster then openRoster() end
    end)

    AddSection("2. Standalone — Altoholic/DataStore No Longer Required",
        "New users: install WBGR and it will learn your characters as you log in. If you already use Altoholic/DataStore, WBGR can also import available saved character data automatically.\n\n" ..
        "Existing users upgrading: update WBGR while Altoholic/DataStore are still installed, then log in at least once so WBGR can migrate the available character information. After that, Altoholic/DataStore are optional — keep them if you use them, or disable/remove them if you do not.")
    FinishSection()

    AddSection("3. Bonus Indicators in Recommendations",
        "A gold star highlights gear with an extra useful bonus compared with similar items at the same item level. The default bonus preference order is Socket > Leech > Speed > Avoidance > Indestructible.")
    FinishSection()

    AddSection("4. Storage Cleanup  |cffffa64d(BETA)|r",
        "Storage Cleanup helps you review gear and decide if it's still needed. Items marked for CLEAN UP are not needed for alts and can be disposed of (AH, disenchant, sell, etc).")
    NavButton("Open Storage Cleanup", function() openGearFinder("CLEANUP") end)

    AddSection("5. Improved Mail Router & Mailbox Compatibility",
        "Improved compatibility with Blizzard's mailbox, TradeSkillMaster (TSM), and Goblin Mailbox. " ..
        "If a replacement mailbox addon prevents WBGR from sending through its interface, WBGR offers an alternative sending interface when you open a mailbox, without requiring you to disable your preferred addon.")
    FinishSection()

    AddSection("6. More Ways to Access WBGR",
        "Open WBGR from WoW's AddOn Compartment near the minimap, a LibDataBroker display addon such as Bazooka, or the standalone minimap button.")
    FinishSection()

    -- Separate the curated highlights from the feedback/contact section.
    y = y - 5
    local divider = content:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(0.45, 0.45, 0.45, 0.65)
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y)
    divider:SetPoint("RIGHT", content, "RIGHT", -10, 0)
    y = y - 22

    -- Support is opt-in only: no popup, chat announcement, or automatic browser action.
    AddSection("Feedback, Bug Reports & Feature Requests",
        "Found a bug, have an idea for a new feature, or need compatibility with another addon? " ..
        "Please leave a comment on WBGR's CurseForge page.")
    y = y - 8
    AddMeasuredText("CurseForge page (click the address to select and copy):", "GameFontHighlightSmall", nil, 14)
    y = y - 5
    local curseForgeAddress = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
    curseForgeAddress:SetSize(440, 22)
    curseForgeAddress:SetPoint("TOPLEFT", content, "TOPLEFT", 10, y)
    curseForgeAddress:SetAutoFocus(false)
    curseForgeAddress:SetText("https://www.curseforge.com/wow/addons/warbound-gear-router")
    curseForgeAddress:SetCursorPosition(0)
    curseForgeAddress:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    curseForgeAddress:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    curseForgeAddress:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    y = y - 30

    content:SetHeight(math.max(1, -y + 14))
    return panel
end

function WGRCreateWhatsNewButton(aboutPage, versionValue)
    local button = CreateFrame("Button", nil, aboutPage, "UIPanelButtonTemplate")
    button:SetSize(94, 20)
    button:SetPoint("LEFT", versionValue, "RIGHT", 15, 0)
    button:SetText("What's New?")
    button:SetScript("OnClick", function()
        if aboutPage.ShowSubtab then aboutPage.ShowSubtab("WHATS_NEW") end
    end)
    return button
end
