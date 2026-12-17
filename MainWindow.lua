-- Main WGR window, roster/settings tabs, and mailed-gear tracker UI/state.

-- ============================================================
-- WGR MAILED-GEAR TRACKER
-- ============================================================

local WGR_MAIL_LIFETIME =
    30 * 24 * 60 * 60

local WGR_MAIL_YELLOW =
    7 * 24 * 60 * 60

local WGR_MAIL_ORANGE =
    3 * 24 * 60 * 60

local WGR_MAIL_RED =
    24 * 60 * 60

local WGRMailTracker = {
    frame = nil,
    rows = {},
    loginReminderShown = false,
}

local WGR_RECENT_ACTIVITY_LIMIT =
    50

function WGRAddRecentActivity(
    text,
    activityType
)
    if not text
        or text == ""
    then
        return
    end

    InitializeDatabase()

    local activity =
        WarboundGearRouterDB.recentActivity

    table.insert(
        activity,
        1,
        {
            timestamp =
                time(),
            type =
                activityType
                or "INFO",
            text =
                tostring(text),
        }
    )

    while #activity
        > WGR_RECENT_ACTIVITY_LIMIT
    do
        table.remove(
            activity
        )
    end

    if WGRRefreshTodoPage then
        WGRRefreshTodoPage()
    end
end

function WGRRefreshTodoPage()
    -- Item-aware MAIL state is the source of truth for whether tracked gear
    -- is still waiting for a roster character.  Older builds could clear the
    -- message-level reminder while leaving mailGearTracking intact, so heal
    -- that missing To Do state before rebuilding the page.
    if WGRMailEnsureTrackedGearReminders then
        WGRMailEnsureTrackedGearReminders()
    end

    local frame =
        WGRMailTracker.frame

    if frame
        and frame.UpdateTodoPage
    then
        frame.UpdateTodoPage()
    end
end


local WGR_MAIL_DEBUG =
    false

function WGRMailDebug(
    text
)
    if not WGR_MAIL_DEBUG then
        return
    end

    print(
        "|cff66ccffWBGR MAIL DEBUG:|r "
        .. tostring(
            text
        )
    )
end


local function WGRMailTrackingTable()
    InitializeDatabase()

    WarboundGearRouterDB.mailTracking =
        WarboundGearRouterDB.mailTracking
        or {}

    return
        WarboundGearRouterDB.mailTracking
end

function WGRMailEnsureTrackedGearReminders()
    InitializeDatabase()

    local gearTracking =
        WarboundGearRouterDB.mailGearTracking

    if type(gearTracking) ~= "table" then
        return false
    end

    local reminderTracking =
        WGRMailTrackingTable()

    local changed = false

    for key, gearEntry in pairs(gearTracking) do
        if type(gearEntry) == "table"
            and type(gearEntry.items) == "table"
            and #gearEntry.items > 0
            and reminderTracking[key] == nil
        then
            local sends = {}
            local seen = {}

            -- Rebuild enough sender/time information for the existing To Do
            -- urgency display without manufacturing extra mail records.  One
            -- record per distinct send signature is sufficient; item-aware
            -- reconciliation remains authoritative for when the task clears.
            for _, item in ipairs(gearEntry.items) do
                local sender =
                    item
                    and item.sender
                    or nil
                local timestamp =
                    tonumber(
                        item
                        and item.sentAt
                    )
                    or tonumber(gearEntry.updated)
                    or time()
                local signature =
                    tostring(sender or "")
                    .. "\031"
                    .. tostring(timestamp)

                if not seen[signature] then
                    seen[signature] = true
                    sends[#sends + 1] = {
                        timestamp = timestamp,
                        sender = sender,
                    }
                end
            end

            if #sends == 0 then
                sends[1] = {
                    timestamp =
                        tonumber(gearEntry.updated)
                        or time(),
                    sender = nil,
                }
            end

            reminderTracking[key] = {
                name = gearEntry.name or key,
                sends = sends,
                itemAwareRebuilt = true,
            }

            changed = true
        end
    end

    return changed
end

function WGRMailRecordSend(
    recipient
)
    if not recipient
        or recipient == ""
    then
        return
    end

    local tracking =
        WGRMailTrackingTable()

    local key, canonical = nil, nil
    if WGRDataGetCanonicalCharacterKey then
        key, canonical = WGRDataGetCanonicalCharacterKey(recipient)
    end
    if not key then
        key = string.lower(tostring(recipient))
        canonical = canonical or recipient
    end

    local entry =
        tracking[key]

    if not entry then
        entry = {
            name = canonical or recipient,
            sends = {},
        }

        tracking[key] =
            entry
    end

    entry.name =
        canonical or recipient

    table.insert(
        entry.sends,
        {
            timestamp =
                time(),
            sender =
                WGRDataGetCurrentCharacterCanonicalIdentity
                and WGRDataGetCurrentCharacterCanonicalIdentity()
                or UnitName(
                    "player"
                ),
        }
    )

    WGRRefreshTodoPage()
end

function WGRMailMarkChecked(
    recipient
)
    if not recipient then
        return
    end

    local tracking =
        WGRMailTrackingTable()

    local existing, key = nil, nil
    if WGRDataGetCharacterMapValue then
        existing, key =
            WGRDataGetCharacterMapValue(tracking, recipient, true)
    else
        key = string.lower(tostring(recipient))
        existing = tracking[key]
    end

    local existed =
        existing ~= nil

    if WGRDataClearCharacterMapValue then
        WGRDataClearCharacterMapValue(tracking, recipient)
    elseif key then
        tracking[key] = nil
    end

    if existed
        and WGRAddRecentActivity
    then
        local pending =
            WGRMailPendingRetrievalActivity

        if pending
            and pending.character
            and (
                WGRDataCharactersEqual
                and WGRDataCharactersEqual(pending.character, recipient)
                or string.lower(tostring(pending.character)) == string.lower(tostring(recipient))
            )
        then
            if not pending.activityLogged then
                WGRAddRecentActivity(
                    tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(recipient) or recipient)
                    .. " retrieved "
                    .. tostring(
                        pending.itemCount
                        or 0
                    )
                    .. " routed item"
                    .. (
                        (pending.itemCount or 0)
                        == 1
                        and ""
                        or "s"
                    )
                    .. " from "
                    .. tostring(
                        pending.mailCount
                        or 0
                    )
                    .. " mail"
                    .. (
                        (pending.mailCount or 0)
                        == 1
                        and ""
                        or "s"
                    )
                    .. ".",
                    "MAIL_RETRIEVED"
                )
            end

            WGRMailPendingRetrievalActivity =
                nil
        else
            WGRAddRecentActivity(
                tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(recipient) or recipient)
                .. " retrieved routed mail.",
                "MAIL_RETRIEVED"
            )
        end
    end

    WGRRefreshTodoPage()

    if WGRScheduleGearFinderRefresh then
        WGRScheduleGearFinderRefresh(
            0.10
        )
    end
end

local function WGRMailOldestTimestamp(
    entry
)
    if not entry
        or type(entry.sends)
            ~= "table"
        or #entry.sends == 0
    then
        return nil
    end

    local oldest =
        nil

    for _, sendRecord
        in ipairs(
            entry.sends
        )
    do
        local timestamp =
            nil

        if type(sendRecord)
            == "number"
        then
            -- Backward compatibility with v0.25/v0.25a.
            timestamp =
                sendRecord

        elseif type(sendRecord)
            == "table"
        then
            timestamp =
                sendRecord.timestamp
        end

        if type(timestamp)
                == "number"
            and (
                not oldest
                or timestamp < oldest
            )
        then
            oldest =
                timestamp
        end
    end

    return oldest
end

local function WGRMailTimeRemaining(
    entry
)
    local oldest =
        WGRMailOldestTimestamp(
            entry
        )

    if not oldest then
        return nil
    end

    return
        (oldest
            + WGR_MAIL_LIFETIME)
        - time()
end

function WGRMailFormatRemaining(
    seconds
)
    if not seconds then
        return "Unknown"
    end

    if seconds <= 0 then
        return "EXPIRED"
    end

    local days =
        math.floor(
            seconds / 86400
        )

    local hours =
        math.floor(
            (seconds % 86400)
            / 3600
        )

    if days > 0 then
        return string.format(
            "%dd %dh left",
            days,
            hours
        )
    end

    local minutes =
        math.max(
            0,
            math.floor(
                (seconds % 3600)
                / 60
            )
        )

    return string.format(
        "%dh %dm left",
        hours,
        minutes
    )
end

local function WGRMailUrgencyColor(
    seconds
)
    if not seconds
        or seconds <= WGR_MAIL_RED
    then
        return
            1.00, 0.20, 0.20
    end

    if seconds
        <= WGR_MAIL_ORANGE
    then
        return
            1.00, 0.55, 0.10
    end

    if seconds
        <= WGR_MAIL_YELLOW
    then
        return
            1.00, 0.85, 0.15
    end

    return
        0.90, 0.90, 0.90
end

function WGRMailGetTrackedList()
    if WGRMailEnsureTrackedGearReminders then
        WGRMailEnsureTrackedGearReminders()
    end

    local tracking =
        WGRMailTrackingTable()

    local list = {}

    for _, entry
        in pairs(tracking)
    do
        local remaining =
            WGRMailTimeRemaining(
                entry
            )

        if remaining then
            table.insert(
                list,
                {
                    name =
                        entry.name,
                    remaining =
                        remaining,
                    oldest =
                        WGRMailOldestTimestamp(
                            entry
                        ),
                }
            )
        end
    end

    table.sort(
        list,
        function(a, b)
            return a.remaining
                < b.remaining
        end
    )

    return list
end


local function WGRNormalizeMailName(
    name
)
    if not name then
        return nil
    end

    if Ambiguate then
        local ok, shortName =
            pcall(
                Ambiguate,
                name,
                "short"
            )

        if ok
            and shortName
            and shortName ~= ""
        then
            return string.lower(
                shortName
            )
        end
    end

    local short =
        tostring(name):match(
            "^([^%-]+)"
        )
        or tostring(name)

    return string.lower(
        short
    )
end

local function WGRCanonicalMailSenderKey(name, recipientIdentity)
    if not name then return nil end

    local canonical =
        WGRDataResolveMailboxCharacterIdentity
        and WGRDataResolveMailboxCharacterIdentity(name, recipientIdentity)
        or (
            WGRDataGetCanonicalCharacterIdentity
            and WGRDataGetCanonicalCharacterIdentity(name)
            or name
        )

    if not canonical or tostring(canonical) == "" then
        return nil
    end

    return string.lower(tostring(canonical))
end

function WGRMailSenderIsTrackedForCurrent(
    sender
)
    local currentName =
        WGRDataGetCurrentCharacterCanonicalIdentity
        and WGRDataGetCurrentCharacterCanonicalIdentity()
        or UnitName("player")

    if not currentName
        or not sender
    then
        return false
    end

    local tracking =
        WGRMailTrackingTable()

    local entry = nil
    if WGRDataGetCharacterMapValue then
        entry = select(1, WGRDataGetCharacterMapValue(tracking, currentName, true))
    else
        entry = tracking[string.lower(tostring(currentName))]
    end

    if not entry then
        return false
    end

    local senderKey =
        WGRCanonicalMailSenderKey(
            sender,
            currentName
        )

    if not senderKey then
        return false
    end

    for _, sendRecord
        in ipairs(
            entry.sends
            or {}
        )
    do
        if type(sendRecord)
            == "table"
            and sendRecord.sender
            and WGRCanonicalMailSenderKey(
                sendRecord.sender,
                currentName
            ) == senderKey
        then
            return true
        end
    end

    return false
end

local function WGRMailExpectedSenderCounts(
    entry
)
    local counts = {}
    local total = 0
    local legacyCount = 0

    if not entry
        or type(entry.sends)
            ~= "table"
    then
        return counts, total, legacyCount
    end

    for _, sendRecord
        in ipairs(
            entry.sends
        )
    do
        if type(sendRecord)
            == "table"
        then
            local sender =
                WGRCanonicalMailSenderKey(
                    sendRecord.sender,
                    entry.name
                )

            if sender then
                counts[sender] =
                    (counts[sender] or 0)
                    + 1

                total =
                    total + 1
            else
                -- Some short-lived development builds stored structured
                -- send records without a usable sender identity. Treat those
                -- the same as the older numeric legacy records so an empty
                -- recipient mailbox can safely purge the stale reminder.
                legacyCount =
                    legacyCount + 1
            end

        elseif type(sendRecord)
            == "number"
        then
            -- Old v0.25/v0.25a records lack sender identity,
            -- so automatic pickup detection cannot safely clear them.
            legacyCount =
                legacyCount + 1
        end
    end

    return counts, total, legacyCount
end

local WGRMailUpdateTrackerFrame

function WGRMailBeginInboxSession()
    local currentName =
        WGRDataGetCurrentCharacterCanonicalIdentity
        and WGRDataGetCurrentCharacterCanonicalIdentity()
        or UnitName(
            "player"
        )

    if not currentName then
        return
    end

    local tracking =
        WGRMailTrackingTable()

    local entry = nil
    if WGRDataGetCharacterMapValue then
        entry = select(1, WGRDataGetCharacterMapValue(tracking, currentName, true))
    else
        entry = tracking[string.lower(tostring(currentName))]
    end

    if not entry then
        return
    end

    entry.seenInInbox =
        false

    entry.maxSeenTrackedMails =
        0

    entry.lastInboxSeenAt =
        nil
end

local function WGRMailScanTrackedInbox()
    if not WGRMail
        or not WGRMail.mailboxOpen
    then
        WGRMailDebug(
            "Inbox scan skipped: mailbox is not open."
        )
        return
    end

    local currentName =
        WGRDataGetCurrentCharacterCanonicalIdentity
        and WGRDataGetCurrentCharacterCanonicalIdentity()
        or UnitName(
            "player"
        )

    if not currentName then
        WGRMailDebug(
            "Inbox scan skipped: current character name unavailable."
        )
        return
    end

    local tracking =
        WGRMailTrackingTable()

    local entry, key = nil, nil
    if WGRDataGetCharacterMapValue then
        entry, key =
            WGRDataGetCharacterMapValue(tracking, currentName, true)
    else
        key = string.lower(tostring(currentName))
        entry = tracking[key]
    end

    if not entry then
        WGRMailDebug(
            "No tracked mail entry exists for "
                .. currentName
                .. "."
        )
        return
    end

    -- Item-aware MAIL tracking is authoritative whenever it has
    -- concrete tracked gear for the current recipient.  The legacy reminder
    -- scanner was designed around WBGR's older message-level "Alt Gear"
    -- tracking and can otherwise clear a Retrieve Mail task merely because
    -- the mailbox was opened (especially for manually-sent tracked gear).
    -- Let WGRMailReconcileTrackedGearInbox() retire/return those actual item
    -- records first; it will clear/update the reminder when the tracked gear
    -- is genuinely gone.
    local itemAwareTracking =
        WarboundGearRouterDB
        and WarboundGearRouterDB.mailGearTracking
    local itemAwareEntry = nil
    if itemAwareTracking then
        if WGRDataGetCharacterMapValue then
            itemAwareEntry = select(1, WGRDataGetCharacterMapValue(itemAwareTracking, currentName, true))
        else
            itemAwareEntry = itemAwareTracking[key]
        end
    end

    if itemAwareEntry
        and type(itemAwareEntry.items) == "table"
        and #itemAwareEntry.items > 0
    then
        WGRMailDebug(
            "Item-aware tracked MAIL gear is still present for "
                .. currentName
                .. "; legacy reminder auto-clear is suppressed."
        )
        return
    end

    WGRMailDebug(
        "Tracked recipient found: "
            .. currentName
    )

    local expectedSenders,
          expectedCount,
          legacyCount =
        WGRMailExpectedSenderCounts(
            entry
        )

    WGRMailDebug(
        string.format(
            "Expected tracked sends: %d; legacy sends without sender data: %d.",
            expectedCount or 0,
            legacyCount or 0
        )
    )

    if legacyCount > 0 then
        local inboxCount =
            GetInboxNumItems
            and select(
                1,
                GetInboxNumItems()
            )
            or 0

        if inboxCount == 0 then
            WGRMailDebug(
                "Mailbox is empty; clearing stale legacy mail-tracking record for "
                    .. currentName
                    .. "."
            )

            -- Legacy senderless records cannot be matched safely to individual
            -- inbox messages.  An entirely empty mailbox is the one state that
            -- proves no tracked legacy mail can remain, so purge only this
            -- character's stale reminder without treating it as a retrieval.
            tracking[key] = nil

            WGRRefreshTodoPage()

            if WGRScheduleGearFinderRefresh then
                WGRScheduleGearFinderRefresh(
                    0.10
                )
            end

            return
        end

        WGRMailDebug(
            "Automatic clearing disabled for this character because one or more tracked sends are legacy records without sender identity."
        )
        return
    end

    if expectedCount <= 0 then
        WGRMailDebug(
            "No sender-aware tracked sends are available for automatic pickup detection."
        )
        return
    end

    local inboxCount =
        GetInboxNumItems
        and select(
            1,
            GetInboxNumItems()
        )
        or 0

    WGRMailDebug(
        "Inbox reports "
            .. tostring(
                inboxCount
            )
            .. " message(s)."
    )

    -- Self-heal sender-aware tracking that was never observed in the
    -- recipient inbox. Same-account mail should arrive immediately, but keep
    -- a short grace period so a transient mailbox/API race cannot erase a
    -- legitimate freshly-sent reminder. Only clear when the entire mailbox
    -- is empty and every sender-aware tracked send is at least 15 minutes old.
    if inboxCount == 0
        and entry.seenInInbox ~= true
    then
        local newestTrackedSendAt = nil
        local allTrackedSendsTimestamped = true

        for _, sendRecord
            in ipairs(
                entry.sends
                or {}
            )
        do
            if type(sendRecord) == "table"
                and WGRCanonicalMailSenderKey(
                    sendRecord.sender,
                    currentName
                )
            then
                local sendTimestamp =
                    tonumber(
                        sendRecord.timestamp
                    )

                if sendTimestamp then
                    newestTrackedSendAt =
                        math.max(
                            newestTrackedSendAt
                                or sendTimestamp,
                            sendTimestamp
                        )
                else
                    allTrackedSendsTimestamped = false
                    break
                end
            end
        end

        local staleGraceSeconds = 15 * 60
        local now = time()

        if allTrackedSendsTimestamped
            and newestTrackedSendAt
            and (now - newestTrackedSendAt)
                >= staleGraceSeconds
        then
            WGRMailDebug(
                "Mailbox is empty and never-seen tracked mail is older than the 15-minute grace period; clearing stale mail reminder for "
                    .. currentName
                    .. "."
            )

            tracking[key] = nil

            WGRRefreshTodoPage()

            if WGRScheduleGearFinderRefresh then
                WGRScheduleGearFinderRefresh(
                    0.10
                )
            end

            return
        end
    end

    local matchingWithItems =
        0

    local matchingWithoutItems =
        0

    for inboxIndex = 1,
        (inboxCount or 0)
    do
        local packageIcon,
              stationeryIcon,
              sender,
              subject,
              money,
              CODAmount,
              daysLeft,
              hasItem =
            GetInboxHeaderInfo(
                inboxIndex
            )

        local normalizedSender =
            WGRCanonicalMailSenderKey(
                sender,
                currentName
            )

        local senderExpected =
            normalizedSender
            and expectedSenders[
                normalizedSender
            ]

        if subject == "Alt Gear"
            and senderExpected
        then
            WGRMailDebug(
                string.format(
                    "Matching Alt Gear found: inbox=%d sender=%s hasItem=%s daysLeft=%s.",
                    inboxIndex,
                    tostring(sender),
                    tostring(hasItem),
                    tostring(daysLeft)
                )
            )

            if hasItem then
                matchingWithItems =
                    matchingWithItems + 1
            else
                matchingWithoutItems =
                    matchingWithoutItems + 1
            end
        end
    end

    WGRMailDebug(
        string.format(
            "Matching tracked mail with attachments: %d; matching tracked mail without attachments: %d.",
            matchingWithItems,
            matchingWithoutItems
        )
    )

    entry.maxSeenTrackedMails =
        math.max(
            entry.maxSeenTrackedMails
                or 0,
            matchingWithItems
        )

    if matchingWithItems > 0 then
        if not entry.seenInInbox then
            WGRMailDebug(
                "Recorded tracked mail as seen in inbox."
            )
        else
            WGRMailDebug(
                "Tracked mail is still present with attachments."
            )
        end

        entry.seenInInbox =
            true

        entry.lastInboxSeenAt =
            time()

        return
    end

    if entry.seenInInbox then
        WGRMailDebug(
            "Previously seen tracked mail no longer has attachments."
        )
    else
        WGRMailDebug(
            "No tracked mail with attachments has been positively seen yet, so the reminder will not be cleared."
        )
    end

    if entry.seenInInbox == true
        and (
            entry.maxSeenTrackedMails
                or 0
        ) >= expectedCount
        and entry.lastInboxSeenAt
    then
        WGRMailDebug(
            "All expected tracked mails were previously observed; clearing mail reminder automatically."
        )

        WGRMailMarkChecked(
            currentName
        )

        -- Keep an already-open Check Mail window in sync immediately.
        -- Do not require the user to rerun /wgr mailcheck.
        if WGRMailTracker.frame
            and WGRMailTracker.frame:IsShown()
        then
            WGRMailUpdateTrackerFrame()

            C_Timer.After(
                0.10,
                function()
                    if WGRMailTracker.frame
                        and WGRMailTracker.frame:IsShown()
                    then
                        WGRMailUpdateTrackerFrame()
                    end
                end
            )
        end
    else
        WGRMailDebug(
            string.format(
                "Reminder retained. seenInInbox=%s, maxSeenTrackedMails=%s, expectedCount=%s.",
                tostring(entry.seenInInbox),
                tostring(
                    entry.maxSeenTrackedMails
                        or 0
                ),
                tostring(
                    expectedCount
                )
            )
        )
    end
end

function WGRMailQueueInboxScan()
    WGRMailDebug(
        "Queueing inbox scan. WGRMail="
            .. tostring(
                WGRMail ~= nil
            )
            .. " mailboxOpen="
            .. tostring(
                WGRMail
                and WGRMail.mailboxOpen
            )
    )

    C_Timer.After(
        0.25,
        function()
            WGRMailDebug(
                "0.25s inbox timer fired. mailboxOpen="
                    .. tostring(
                        WGRMail
                        and WGRMail.mailboxOpen
                    )
            )

            if not WGRMail then
                WGRMailDebug(
                    "0.25s scan aborted: WGRMail table is nil."
                )
                return
            end

            if not WGRMail.mailboxOpen then
                WGRMailDebug(
                    "0.25s scan aborted: mailboxOpen is false."
                )
                return
            end

            WGRMailDebug(
                "0.25s scan calling WGRMailScanTrackedInbox()."
            )

            local ok, err =
                pcall(
                    WGRMailScanTrackedInbox
                )

            if not ok then
                WGRMailDebug(
                    "0.25s scan ERROR: "
                        .. tostring(err)
                )
            end
        end
    )

    C_Timer.After(
        0.75,
        function()
            WGRMailDebug(
                "0.75s inbox timer fired. mailboxOpen="
                    .. tostring(
                        WGRMail
                        and WGRMail.mailboxOpen
                    )
            )

            if not WGRMail then
                WGRMailDebug(
                    "0.75s scan aborted: WGRMail table is nil."
                )
                return
            end

            if not WGRMail.mailboxOpen then
                WGRMailDebug(
                    "0.75s scan aborted: mailboxOpen is false."
                )
                return
            end

            WGRMailDebug(
                "0.75s scan calling WGRMailScanTrackedInbox()."
            )

            local ok, err =
                pcall(
                    WGRMailScanTrackedInbox
                )

            if not ok then
                WGRMailDebug(
                    "0.75s scan ERROR: "
                        .. tostring(err)
                )
            end
        end
    )
end

local WGRMainActiveTab =
    "MAIL"

local WGRClassDisplayNames = {
    WARRIOR = "Warrior",
    PALADIN = "Paladin",
    HUNTER = "Hunter",
    ROGUE = "Rogue",
    PRIEST = "Priest",
    DEATHKNIGHT = "Death Knight",
    SHAMAN = "Shaman",
    MAGE = "Mage",
    WARLOCK = "Warlock",
    MONK = "Monk",
    DRUID = "Druid",
    DEMONHUNTER = "Demon Hunter",
    EVOKER = "Evoker",
}


local WGRClassAbbreviations = {
    Warrior = "WAR", Paladin = "PAL", Hunter = "HUN",
    Rogue = "ROG", Priest = "PRI", ["Death Knight"] = "DK",
    Shaman = "SHM", Mage = "MAG", Warlock = "WL",
    Monk = "MNK", Druid = "DRU", ["Demon Hunter"] = "DH",
    Evoker = "EVO",
}

local WGRSpecAbbreviations = {
    ["Beast Mastery"] = "BM", Marksmanship = "MM", Survival = "SV",
    Retribution = "Ret", Protection = "Prot", Holy = "Holy",
    Discipline = "Disc", Shadow = "Shadow", Blood = "Blood",
    Frost = "Frost", Unholy = "Unholy", Elemental = "Ele",
    Enhancement = "Enh", Restoration = "Resto", Arcane = "Arc",
    Fire = "Fire", Affliction = "Aff", Demonology = "Demo",
    Destruction = "Dest", Brewmaster = "Brew", Mistweaver = "MW",
    Windwalker = "WW", Balance = "Bal", Feral = "Feral",
    Guardian = "Guard", Havoc = "Havoc", Vengeance = "Veng",
    Devastation = "Dev", Preservation = "Pres", Augmentation = "Aug",
    Assassination = "Assn", Outlaw = "Outlaw", Subtlety = "Sub",
    Arms = "Arms", Fury = "Fury",
}


local function WGRGetRosterClassName(
    characterName,
    character
)
    local remembered =
        GetRememberedSpec(
            characterName
        )

    if remembered
        and remembered.class
    then
        return
            WGRClassDisplayNames[
                remembered.class
            ]
            or remembered.class
    end

    if character
        and WGRDataProviderHas("GetCharacterClass")
    then
        local className =
            WGRDataGetCharacterClass(
                character
            )

        if className then
            return className
        end
    end

    return "Unknown"
end

local function WGRRefreshGearFinderIfOpen()
    if WGRScheduleGearFinderRefresh then
        WGRScheduleGearFinderRefresh(
            0.10
        )
    end

    -- Gather Gear is scoped to the current character's effective Spec Mode,
    -- selected specs, and weapon eligibility. Reuse the existing live locator
    -- notifier so an already-open Gather Gear view updates immediately when
    -- those roster settings change.
    if WGRNotifyGearSearchChanged then
        WGRNotifyGearSearchChanged()
    end
end

function WGRUpdateOpenRouterButton()
    local frame =
        WGRMailTracker.frame

    if not frame
        or not frame.openRouterButton
    then
        return
    end

    local mailboxOpen =
        WGRMail
        and WGRMail.mailboxOpen

    frame.openRouterButton:SetEnabled(
        mailboxOpen
        and true
        or false
    )

    if frame.routerRequirement then
        frame.routerRequirement:SetShown(
            not mailboxOpen
        )

        frame.routerRequirement:SetText(
            "Open a mailbox to use the Mail Router."
        )
    end
end

local function WGRUpdateMailTabLabel(
    count
)
    local frame =
        WGRMailTracker.frame

    if frame
        and frame.tabs
        and frame.tabs.MAIL
    then
        if frame.tabs.MAIL.label then
            frame.tabs.MAIL.label:SetText(
                string.format(
                    "To Do (%d)",
                    count or 0
                )
            )
        end
    end
end

local function WGRMailReminderText(
    list
)
    local lines = {}

    for _, entry
        in ipairs(list)
    do
        table.insert(
            lines,
            tostring(
                WGRDataFormatCharacterDisplayName
                and WGRDataFormatCharacterDisplayName(entry.name)
                or entry.name
            )
                .. " - "
                .. WGRMailFormatRemaining(
                    entry.remaining
                )
        )
    end

    return table.concat(
        lines,
        "\n"
    )
end

local WGRTodoClassSpecs = {
    WARRIOR = {
        { id = 71, name = "Arms" },
        { id = 72, name = "Fury" },
        { id = 73, name = "Protection" },
    },
    PALADIN = {
        { id = 65, name = "Holy" },
        { id = 66, name = "Protection" },
        { id = 70, name = "Retribution" },
    },
    HUNTER = {
        { id = 253, name = "Beast Mastery" },
        { id = 254, name = "Marksmanship" },
        { id = 255, name = "Survival" },
    },
    ROGUE = {
        { id = 259, name = "Assassination" },
        { id = 260, name = "Outlaw" },
        { id = 261, name = "Subtlety" },
    },
    PRIEST = {
        { id = 256, name = "Discipline" },
        { id = 257, name = "Holy" },
        { id = 258, name = "Shadow" },
    },
    DEATHKNIGHT = {
        { id = 250, name = "Blood" },
        { id = 251, name = "Frost" },
        { id = 252, name = "Unholy" },
    },
    SHAMAN = {
        { id = 262, name = "Elemental" },
        { id = 263, name = "Enhancement" },
        { id = 264, name = "Restoration" },
    },
    MAGE = {
        { id = 62, name = "Arcane" },
        { id = 63, name = "Fire" },
        { id = 64, name = "Frost" },
    },
    WARLOCK = {
        { id = 265, name = "Affliction" },
        { id = 266, name = "Demonology" },
        { id = 267, name = "Destruction" },
    },
    MONK = {
        { id = 268, name = "Brewmaster" },
        { id = 270, name = "Mistweaver" },
        { id = 269, name = "Windwalker" },
    },
    DRUID = {
        { id = 102, name = "Balance" },
        { id = 103, name = "Feral" },
        { id = 104, name = "Guardian" },
        { id = 105, name = "Restoration" },
    },
    DEMONHUNTER = {
        { id = 577, name = "Havoc" },
        { id = 581, name = "Vengeance" },
    },
    EVOKER = {
        { id = 1467, name = "Devastation" },
        { id = 1468, name = "Preservation" },
        { id = 1473, name = "Augmentation" },
    },
}

local WGRTodoClassTokenByName = {
    Warrior = "WARRIOR",
    Paladin = "PALADIN",
    Hunter = "HUNTER",
    Rogue = "ROGUE",
    Priest = "PRIEST",
    ["Death Knight"] = "DEATHKNIGHT",
    Shaman = "SHAMAN",
    Mage = "MAGE",
    Warlock = "WARLOCK",
    Monk = "MONK",
    Druid = "DRUID",
    ["Demon Hunter"] = "DEMONHUNTER",
    Evoker = "EVOKER",
}

local function WGRTodoPriorityPositions()
    local positions = {}

    for index, name
        in ipairs(
            GetActiveRoutingPriority()
            or {}
        )
    do
        positions[
            string.lower(
                tostring(name)
            )
        ] =
            index
    end

    return positions
end

local function WGRTodoLatestMailSendToken(
    name
)
    local tracking =
        WGRMailTrackingTable()

    local entry = nil
    if WGRDataGetCharacterMapValue then
        entry = select(1, WGRDataGetCharacterMapValue(tracking, name, true))
    else
        entry = tracking[string.lower(tostring(name))]
    end

    if not entry
        or type(entry.sends)
            ~= "table"
    then
        return "0:0"
    end

    local latest = 0

    for _, send
        in ipairs(entry.sends)
    do
        latest =
            math.max(
                latest,
                tonumber(
                    send.timestamp
                )
                or 0
            )
    end

    return
        tostring(latest)
        .. ":"
        .. tostring(
            #entry.sends
        )
end

local function WGRTodoIsDismissed(
    dismissKey
)
    if not dismissKey then
        return false
    end

    InitializeDatabase()

    return
        WarboundGearRouterDB.todoDismissals[
            dismissKey
        ]
        ~= nil
end

-- A DISPOSE reminder is a snoozable To Do, NOT a disposal operation.
-- Deliberate inventory checks restore only the reminder for currently visible,
-- GUID-verified DISPOSE copies. The verified Storage Cleanup staging path may
-- also invoke this after an explicit SURPLUS -> Bags action so restaging the
-- same GUID can revive a reminder the user dismissed during an earlier batch.
-- Passive scans, To Do redraws and /reload never invoke this function and
-- cannot clear a manual dismissal.
function WGRRestoreDisposeTodoAfterManualScan(source)
    if source~='BAGS' and source~='PERSONAL_BANK' and source~='ALL' then
        return 0
    end
    if not (WGRStorageCleanupGetSettings and WGRStorageCleanupGetSettings().enabled
        and WGRStorageCleanupCountCurrentMarked) then return 0 end
    local character=WGRDataGetCurrentCharacterCanonicalIdentity and WGRDataGetCurrentCharacterCanonicalIdentity() or (UnitName and UnitName('player'))
    if not character or character=='' then return 0 end
    InitializeDatabase()
    local dismissed=WarboundGearRouterDB.todoDismissals
    if type(dismissed)~='table' then return 0 end
    local restored=0
    for _,where in ipairs({{'BAGS','BAG'},{'PERSONAL_BANK','PBK'}}) do
        if source=='ALL' or source==where[1] then
            local count,signature=WGRStorageCleanupCountCurrentMarked(where[1])
            if count and count>0 then
                local key='DISPOSE:'..character..':'..where[2]..':'..
                    tostring(signature or count)
                if dismissed[key] then
                    dismissed[key]=nil
                    restored=restored+1
                end
            end
        end
    end
    if restored>0 and WGRRefreshTodoPage then WGRRefreshTodoPage() end
    return restored
end

local function WGRTodoSelectedSpecs(
    characterName,
    character
)
    local remembered =
        GetRememberedSpec(
            characterName
        )

    -- Initialization requires an actually usable specialization. Characters
    -- below level 10 legitimately have no specialization yet, and characters
    -- whose level is still unknown may also be below the unlock threshold.
    -- Keep their configured ALL/CUSTOM routing intent active, but never create
    -- an impossible Initialize reminder until WBGR knows they are level 10+.
    local level = WGRDataGetCharacterLevel and WGRDataGetCharacterLevel(character) or nil
    if not tonumber(level) or tonumber(level) < 10 then
        return {}
    end

    local classToken =
        remembered
        and remembered.class
        or nil

    if not classToken then
        local className =
            WGRGetRosterClassName(
                characterName,
                character
            )

        classToken =
            WGRTodoClassTokenByName[
                className
            ]
    end

    local classSpecs =
        WGRTodoClassSpecs[
            classToken
            or ""
        ]
        or {}

    local mode =
        WGRGetEffectiveSpecMode(
            characterName
        )

    if mode == "CURRENT" then
        if remembered
            and remembered.specID
        then
            for _, spec
                in ipairs(classSpecs)
            do
                if spec.id
                    == remembered.specID
                then
                    return {
                        spec
                    }
                end
            end

            return {
                {
                    id =
                        remembered.specID,
                    name =
                        remembered.specName
                        or tostring(
                            remembered.specID
                        ),
                }
            }
        end

        return {}
    end

    if mode == "CUSTOM" then
        local custom =
            WGRGetCustomSpecs(
                characterName
            )
            or {}

        local result = {}

        for _, spec
            in ipairs(classSpecs)
        do
            if custom[
                tostring(spec.id)
            ] == true
            then
                result[
                    #result + 1
                ] =
                    spec
            end
        end

        return result
    end

    return classSpecs
end

local function WGRTodoMissingSpecs(
    characterName,
    character
)
    local selected =
        WGRTodoSelectedSpecs(
            characterName,
            character
        )

    if #selected == 0 then
        return {}
    end

    local key =
        WGRDataGetCanonicalCharacterKey
        and WGRDataGetCanonicalCharacterKey(characterName)
        or string.lower(tostring(characterName))

    local baselines = nil
    if WGRDataGetCharacterMapValue then
        baselines = WGRDataGetCharacterMapValue(
            WarboundGearRouterDB.specWeaponBaselines,
            characterName,
            true
        )
    else
        baselines = WarboundGearRouterDB.specWeaponBaselines[key]
    end
    baselines = baselines or {}

    local missing = {}

    for _, spec
        in ipairs(selected)
    do
        if not spec or not spec.id or not spec.name or tostring(spec.name) == "" then
            -- Never emit a malformed "Initialize" task such as "switch to ,".
        else
        local baseline =
            baselines[
                tostring(spec.id)
            ]

        -- A To Do initialization reminder should reflect the same effective
        -- complete weapon baseline used by routing and the Custom Weapons UI,
        -- not just the raw per-spec record.  Preserve the existing behavior
        -- that an inherited partial setup is sufficient to stop initialization
        -- nagging while WGR waits for future routed gear.
        local routingReady =
            baseline
            and baseline.weaponConfigState
                == "INITIALIZED"

        if WGRGetEffectiveSpecWeaponBaseline then
            local effectiveLevel =
                WGRGetEffectiveSpecWeaponBaseline(
                    characterName,
                    character,
                    spec.id
                )

            if (tonumber(effectiveLevel) or 0) > 0 then
                routingReady = true
            end
        end

        if not routingReady
            and WGRGetInheritedWeaponBaselineForRouting
        then
            local inherited =
                WGRGetInheritedWeaponBaselineForRouting(
                    characterName,
                    spec.id
                )

            if inherited
                and (
                    inherited.weaponConfigState
                        == "INHERITED_COMPLETE"
                    or inherited.weaponConfigState
                        == "INHERITED_PARTIAL"
                )
            then
                routingReady = true
            end
        end

        local acceptedByCharacter = nil
        if WarboundGearRouterDB.acceptedIncompleteWeaponBaselines then
            if WGRDataGetCharacterMapValue then
                acceptedByCharacter = WGRDataGetCharacterMapValue(
                    WarboundGearRouterDB.acceptedIncompleteWeaponBaselines,
                    characterName,
                    true
                )
            else
                acceptedByCharacter = WarboundGearRouterDB.acceptedIncompleteWeaponBaselines[key]
            end
        end
        local acceptedIncomplete = acceptedByCharacter
            and acceptedByCharacter[tostring(spec.id)] == true

        if not routingReady and not acceptedIncomplete then
            missing[
                #missing + 1
            ] =
                spec
        end
        end
    end

    return missing
end

local function WGRTodoSpecDismissKey(
    characterName,
    missing
)
    local key =
        WGRDataGetCanonicalCharacterKey
        and WGRDataGetCanonicalCharacterKey(characterName)
        or string.lower(tostring(characterName))

    local attempts = nil
    if WGRDataGetCharacterMapValue then
        attempts = WGRDataGetCharacterMapValue(
            WarboundGearRouterDB.todoSpecAttempts,
            characterName,
            true
        )
    else
        attempts = WarboundGearRouterDB.todoSpecAttempts[key]
    end
    attempts = attempts or {}

    local parts = {}

    for _, spec
        in ipairs(missing)
    do
        parts[
            #parts + 1
        ] =
            tostring(spec.id)
            .. ":"
            .. tostring(
                attempts[
                    tostring(spec.id)
                ]
                or 0
            )
    end

    table.sort(parts)

    return
        "INIT:"
        .. key
        .. ":"
        .. table.concat(
            parts,
            ","
        )
end

local function WGRTodoBuildList()
    InitializeDatabase()

    local todo = {}
    local priority =
        WGRTodoPriorityPositions()

    -- Priority 1: routed mail retrieval, soonest expiration first.
    for _, entry
        in ipairs(
            WGRMailGetTrackedList()
        )
    do
        local dismissKey =
            "MAIL:"
            .. string.lower(
                tostring(entry.name)
            )
            .. ":"
            .. WGRTodoLatestMailSendToken(
                entry.name
            )

        if not WGRTodoIsDismissed(
            dismissKey
        )
        then
            todo[
                #todo + 1
            ] = {
                kind =
                    "MAIL_RETRIEVE",
                priority =
                    1,
                sortValue =
                    entry.remaining
                    or math.huge,
                character =
                    entry.name,
                title =
                    tostring(
                        WGRDataFormatCharacterDisplayName
                        and WGRDataFormatCharacterDisplayName(entry.name)
                        or entry.name
                    )
                    .. " — Retrieve Mail",
                detail =
                    "WBGR gear is waiting in the mailbox.",
                urgency =
                    "Time Remaining: "
                    .. WGRMailFormatRemaining(
                        entry.remaining
                    ),
                remaining =
                    entry.remaining,
                dismissKey =
                    dismissKey,
            }
        end
    end

    -- Priority 2: missing selected-spec baselines, global priority order.
    for _, characterName
        in ipairs(
            GetActiveRoutingPriority()
            or {}
        )
    do
        local character =
            FindCharacterByName(
                characterName
            )

        local missing =
            WGRTodoMissingSpecs(
                characterName,
                character
            )

        if #missing > 0 then
            local names = {}

            for _, spec
                in ipairs(missing)
            do
                names[
                    #names + 1
                ] =
                    spec.name
            end

            local dismissKey =
                WGRTodoSpecDismissKey(
                    characterName,
                    missing
                )

            if not WGRTodoIsDismissed(
                dismissKey
            )
            then
                local plural =
                    #names > 1

                todo[
                    #todo + 1
                ] = {
                    kind =
                        "INITIALIZE_SPECS",
                    priority =
                        2,
                    sortValue =
                        priority[
                            string.lower(
                                tostring(
                                    characterName
                                )
                            )
                        ]
                        or 9999,
                    character =
                        characterName,
                    title =
                        tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                        .. " — Initialize "
                        .. table.concat(
                            names,
                            ", "
                        ),
                    detail =
                        "Log onto "
                        .. tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                        .. ", switch to "
                        .. (
                            plural
                            and "each listed spec"
                            or tostring(names[1])
                        )
                        .. ", and equip the gear you want WBGR to use.",
                    urgency =
                        "ASAP — Routing setup incomplete",
                    dismissKey =
                        dismissKey,
                }
            end
        end
    end

    -- Priority 3: outgoing routed gear by character and physical source.
    -- BAG and Personal Bank are intentionally separate To Do entries because
    -- they require different actions.
    for _, characterName
        in ipairs(
            GetActiveRoutingPriority()
            or {}
        )
    do
        local key =
            WGRDataGetCanonicalCharacterKey
            and WGRDataGetCanonicalCharacterKey(characterName)
            or string.lower(tostring(characterName))

        local snapshot = nil
        if WGRDataGetCharacterMapValue then
            snapshot = WGRDataGetCharacterMapValue(
                WarboundGearRouterDB.todoGearSnapshots,
                characterName,
                true
            )
        else
            snapshot = WarboundGearRouterDB.todoGearSnapshots[key]
        end

        if snapshot then
            local bagCount =
                tonumber(
                    snapshot.bagSendCount
                )
                or 0

            local pbkCount =
                tonumber(
                    snapshot.personalBankSendCount
                )
                or 0

            local bagWarbandOnlyCount =
                tonumber(
                    snapshot.bagWarbandOnlyCount
                )
                or 0

            local pbkWarbandOnlyCount =
                tonumber(
                    snapshot.personalBankWarbandOnlyCount
                )
                or 0

            if bagCount > 0 then
                local dismissKey =
                    "SEND_BAGS:"
                    .. key
                    .. ":"
                    .. tostring(
                        snapshot.scanID
                        or 0
                    )

                if not WGRTodoIsDismissed(
                    dismissKey
                )
                then
                    todo[
                        #todo + 1
                    ] = {
                        kind =
                            "SEND_BAGS",
                        priority =
                            3,
                        sortValue =
                            priority[key]
                            or 9999,
                        character =
                            characterName,
                        count =
                            bagCount,
                        title =
                            tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                            .. " — Send "
                            .. tostring(bagCount)
                            .. " Item"
                            .. (
                                bagCount == 1
                                and ""
                                or "s"
                            )
                            .. " (BAG)",
                        detail =
                            tostring(bagCount)
                            .. " routed item"
                            .. (
                                bagCount == 1
                                and " is"
                                or "s are"
                            )
                            .. " ready in Bags."
                            .. "\nOpen a mailbox, or deposit "
                            .. (
                                bagCount == 1
                                and "it"
                                or "them"
                            )
                            .. " in the Warband Bank.",
                        dismissKey =
                            dismissKey,
                        action =
                            "SEND_BAGS",
                    }
                end
            end

            if bagWarbandOnlyCount > 0 then
                local dismissKey =
                    "WBK_ONLY_BAGS:"
                    .. key
                    .. ":"
                    .. tostring(
                        snapshot.scanID
                        or 0
                    )

                if not WGRTodoIsDismissed(
                    dismissKey
                )
                then
                    todo[#todo + 1] = {
                        kind = "WBK_ONLY_BAGS",
                        priority = 3,
                        sortValue = priority[key] or 9999,
                        character = characterName,
                        count = bagWarbandOnlyCount,
                        title =
                            tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                            .. " — Move "
                            .. tostring(bagWarbandOnlyCount)
                            .. " BoE Item"
                            .. (bagWarbandOnlyCount == 1 and "" or "s")
                            .. " to WBK (BAG)",
                        detail =
                            tostring(bagWarbandOnlyCount)
                            .. " BoE item"
                            .. (bagWarbandOnlyCount == 1 and " is" or "s are")
                            .. " routed to an off-realm character and cannot be mailed cross-realm."
                            .. "\nDeposit "
                            .. (bagWarbandOnlyCount == 1 and "it" or "them")
                            .. " into the Warband Bank.",
                        dismissKey = dismissKey,
                        action = "WBK_ONLY_BAGS",
                    }
                end
            end

            if pbkCount > 0 then
                local dismissKey =
                    "SEND_PBK:"
                    .. key
                    .. ":"
                    .. tostring(
                        snapshot.scanID
                        or 0
                    )

                if not WGRTodoIsDismissed(
                    dismissKey
                )
                then
                    todo[
                        #todo + 1
                    ] = {
                        kind =
                            "SEND_PERSONAL_BANK",
                        priority =
                            3,
                        sortValue =
                            priority[key]
                            or 9999,
                        character =
                            characterName,
                        count =
                            pbkCount,
                        title =
                            tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                            .. " — Send "
                            .. tostring(pbkCount)
                            .. " Item"
                            .. (
                                pbkCount == 1
                                and ""
                                or "s"
                            )
                            .. " (PBK)",
                        detail =
                            tostring(pbkCount)
                            .. " routed item"
                            .. (
                                pbkCount == 1
                                and " is"
                                or "s are"
                            )
                            .. " waiting in Personal Bank."
                            .. "\nMove "
                            .. (
                                pbkCount == 1
                                and "it"
                                or "them"
                            )
                            .. " to the Warband Bank or Bags.",
                        dismissKey =
                            dismissKey,
                        action =
                            "SEND_PBK",
                    }
                end
            end

            if pbkWarbandOnlyCount > 0 then
                local dismissKey =
                    "WBK_ONLY_PBK:"
                    .. key
                    .. ":"
                    .. tostring(
                        snapshot.scanID
                        or 0
                    )

                if not WGRTodoIsDismissed(
                    dismissKey
                )
                then
                    todo[#todo + 1] = {
                        kind = "WBK_ONLY_PBK",
                        priority = 3,
                        sortValue = priority[key] or 9999,
                        character = characterName,
                        count = pbkWarbandOnlyCount,
                        title =
                            tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
                            .. " — Move "
                            .. tostring(pbkWarbandOnlyCount)
                            .. " BoE Item"
                            .. (pbkWarbandOnlyCount == 1 and "" or "s")
                            .. " to WBK (PBK)",
                        detail =
                            tostring(pbkWarbandOnlyCount)
                            .. " BoE item"
                            .. (pbkWarbandOnlyCount == 1 and " is" or "s are")
                            .. " routed to an off-realm character and cannot be mailed cross-realm."
                            .. "\nMove "
                            .. (pbkWarbandOnlyCount == 1 and "it" or "them")
                            .. " directly from Personal Bank to the Warband Bank.",
                        dismissKey = dismissKey,
                        action = "WBK_ONLY_PBK",
                    }
                end
            end
        end
    end

    -- v0.68p/v0.73v: disposal mail has its own transfer ledger, independent
    -- of ordinary gear mail and Removed/Ignored roster membership. A mailbox
    -- session that proves the tracked message is ABSENT changes the task to a
    -- manual-resolution state; absence alone never pretends receipt occurred.
    if WGRDisposalMailPendingList then
        for _,pending in ipairs(WGRDisposalMailPendingList()) do
            local stateToken=pending.needsResolution and 'RESOLVE' or 'RETRIEVE'
            local key='DISPOSE_MAIL:'..stateToken..':'..string.lower(pending.name)..':'..
                tostring(pending.token or pending.oldest)
            if not WGRTodoIsDismissed(key) then
                if pending.needsResolution then
                    todo[#todo+1]={kind='DISPOSAL_MAIL_RESOLVE',priority=1,
                        sortValue=pending.oldest,character=pending.name,count=pending.count,
                        disposalMailBatchIds=pending.batchIds,
                        title=tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(pending.name) or pending.name)..' — Resolve '..pending.count..' DISPOSE Mail Record'..
                            (pending.count==1 and '' or 's'),
                        detail='WBGR still has DISPOSE transfer records, but the tracked mail is no longer in this mailbox. If you already retrieved or otherwise handled these items, confirm Resolve to close the stale records. No physical item will be changed.',
                        dismissKey=key}
                else
                    todo[#todo+1]={kind='DISPOSAL_MAIL_RETRIEVE',priority=1,
                        sortValue=pending.oldest,character=pending.name,count=pending.count,
                        disposalMailBatchIds=pending.batchIds,
                        title=tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(pending.name) or pending.name)..' — Retrieve '..pending.count..' DISPOSE Mail Item'..
                            (pending.count==1 and '' or 's'),
                        detail=tostring(pending.count)..' DISPOSE item'..(pending.count==1 and ' is' or 's are')..' waiting in the mail.'..
                            (pending.returned and '\nReturned disposal mail may be waiting on the original sender.' or ''),
                        dismissKey=key}
                end
            end
        end
    end

    -- A pending DISPOSE mail ledger is not proof that any particular live Bag
    -- copy is its missing attachment. Do NOT silently subtract link-only
    -- guesses from normal routing counts. Warn alongside those tasks until a
    -- positively GUID-verified adoption or explicitly confirmed recovery.
    if WGRDisposalMailPendingList then
        local pendingOwners={}
        for _,group in ipairs(WGRDisposalMailPendingList()) do
            local key=string.lower(group.name)
            pendingOwners[key]=(pendingOwners[key] or 0)+(group.count or 0)
        end
        for _,task in ipairs(todo) do
            if task.kind=='SEND_BAGS' and task.character and
                pendingOwners[string.lower(task.character)] then
                task.detail=task.detail..'\nCAUTION: This character has unresolved DISPOSE mail ('..
                    pendingOwners[string.lower(task.character)]..
                    ' copies). Verify which physical items are involved before routing; the Send count may include them.'
            end
        end
    end

    -- v0.68j: DISPOSE is an action/task, never a fictitious destination alt.
    -- List only LIVE physically verified marks belonging to the logged-in
    -- character. A closed PBK or offline alt is not assumed empty or fresh.
    if WGRStorageCleanupGetSettings and WGRStorageCleanupGetSettings().enabled
        and WGRStorageCleanupCountCurrentMarked then
        local playerName=WGRDataGetCurrentCharacterCanonicalIdentity and WGRDataGetCurrentCharacterCanonicalIdentity() or (UnitName and UnitName('player'))
        -- DISPOSE tasks are not routing tasks: an intentionally Removed
        -- disposal alt still needs to complete its manually chosen disposal.
        if playerName then
            local disposeSettings=WGRStorageCleanupGetSettings()
            local playerDisplay=tostring(WGRDataFormatCharacterDisplayName and
                WGRDataFormatCharacterDisplayName(playerName) or playerName)
            local function DisposalTarget(binding)
                local key=binding=='WARBAND' and 'warboundRecipient' or
                    (binding=='BOE' and 'boeRecipient' or nil)
                local target=key and disposeSettings and disposeSettings[key] or nil
                if target=='CURRENT' then target=playerName end
                return target
            end
            for _,where in ipairs({{'BAGS','BAG'},{'PERSONAL_BANK','PBK'}}) do
                local total,signature,bindingCounts,bindingRecords=
                    WGRStorageCleanupCountCurrentMarked(where[1])
                if total>0 then
                    -- v0.73bj: DISPOSE uses the same binding/destination
                    -- transport policy as normal routed gear. Split the To Do
                    -- by binding whenever the available movement differs so an
                    -- off-realm BoE can never be presented as mailable.
                    for _,binding in ipairs({'WARBAND','BOE','UNKNOWN'}) do
                        local count=tonumber(bindingCounts and bindingCounts[binding]) or 0
                        if count>0 then
                            local target=DisposalTarget(binding)
                            local transport=(binding~='UNKNOWN' and target and
                                WGRGetGearTransportPolicy and
                                WGRGetGearTransportPolicy(binding,target)) or nil
                            local bindingLabel=binding=='WARBAND' and 'Warbound' or
                                (binding=='BOE' and 'BoE' or '')
                            local locationLabel=where[2]=='BAG' and 'Bags' or 'Personal Bank'
                            local title
                            if binding=='BOE' and transport==WGR_TRANSPORT_WBK_ONLY then
                                title=playerDisplay..' — Move '..count..' DISPOSE BoE Item'..
                                    (count==1 and '' or 's')..' to WBK ('..
                                    (where[2]=='BAG' and 'BAG' or 'PBK')..')'
                            else
                                title=playerDisplay..' — Dispose '..count..
                                    (bindingLabel~='' and (' '..bindingLabel) or '')..
                                    ' Item'..(count==1 and '' or 's')..' ('..locationLabel..')'
                            end
                            local dismissKey='DISPOSE:'..playerName..':'..where[2]..':'..
                                binding..':'..tostring(signature or total)
                            if not WGRTodoIsDismissed(dismissKey) then
                                todo[#todo+1]={kind='DISPOSE_GEAR',action='DISPOSE_GEAR',
                                    priority=4,sortValue=0,character=playerName,count=count,
                                    disposeSource=where[2],disposeBinding=binding,
                                    disposeRecipient=target,disposeTransport=transport,
                                    disposeBindingCounts=bindingCounts,
                                    disposeBindingRecords=bindingRecords and bindingRecords[binding] or nil,
                                    title=title,
                                    detail=(count==1 and '1 item is marked DISPOSE.' or tostring(count)..' items are marked DISPOSE.')..
                                        '\nOpen Gear Finder to review or Undispose '..(count==1 and 'it.' or 'them.'),
                                    dismissKey=dismissKey,
                                }
                            end
                        end
                    end
                end
            end
        end
        -- v0.73v: WBK DISPOSE copies are shared storage, so attribute the To Do
        -- to the configured disposal recipient for the item's live binding.
        -- Report only exact marked copies while the WBK is actually open.
        if WGRStorageCleanupWarbandDisposeTodoGroups then
            for _,group in ipairs(WGRStorageCleanupWarbandDisposeTodoGroups()) do
                local count=tonumber(group.count) or 0
                if count>0 then
                    local binding=group.binding
                    local bindingLabel=binding=='WARBAND' and 'Warbound' or
                        (binding=='BOE' and 'BoE' or '')
                    local dismissKey='DISPOSE:'..tostring(group.name)..':WBK:'..
                        tostring(binding or 'UNKNOWN')..':'..tostring(group.signature or count)
                    if not WGRTodoIsDismissed(dismissKey) then
                        todo[#todo+1]={kind='DISPOSE_GEAR',action='DISPOSE_GEAR',
                            priority=4,sortValue=0,character=group.name,count=count,
                            disposeSource='WBK',disposeBinding=binding,
                            disposeWbkLive=group.liveObserved and true or false,
                            disposeWbkRecords=group.liveObserved and group.records or nil,
                            title=tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(group.name) or group.name)..' — Retrieve '..count..' DISPOSE '..
                                (bindingLabel~='' and (bindingLabel..' ') or '')..'Item'..
                                (count==1 and '' or 's')..' (WBK)',
                            detail=(count==1 and ('1 '..(bindingLabel~='' and (bindingLabel..' ') or '')..'item marked DISPOSE is waiting in the Warband Bank.') or
                                tostring(count)..' '..(bindingLabel~='' and (bindingLabel..' ') or '')..'items marked DISPOSE are waiting in the Warband Bank.')..
                                '\nMove '..(count==1 and 'it' or 'them')..' to Bags when ready.',
                            dismissKey=dismissKey,
                        }
                    end
                end
            end
        end
    end

    -- Lowest-priority current Warband Bank routing snapshot.
    local warbank =
        WarboundGearRouterDB.todoWarbankSnapshot

    if warbank
        and (
            tonumber(
                warbank.sendCount
            )
            or 0
        ) > 0
    then
        local count =
            tonumber(
                warbank.sendCount
            )
            or 0

        local dismissKey =
            "WARBANK:"
            .. tostring(
                warbank.scanID
                or 0
            )

        if not WGRTodoIsDismissed(
            dismissKey
        )
        then
            todo[
                #todo + 1
            ] = {
                kind =
                    "SEND_WARBANK",
                priority =
                    5,
                sortValue =
                    9999,
                character =
                    "Warband Bank",
                count =
                    count,
                title =
                    "Warband Bank — Send "
                    .. tostring(count)
                    .. " Item"
                    .. (
                        count == 1
                        and ""
                        or "s"
                    ),
                detail =
                    tostring(count)
                    .. " routed item"
                    .. (
                        count == 1
                        and " is"
                        or "s are"
                    )
                    .. " waiting safely in the Warband Bank.",
                dismissKey =
                    dismissKey,
                action =
                    "GEAR_FINDER",
            }
        end
    end

    local sortMode =
        WarboundGearRouterDB.todoSortMode
        or "URGENCY"

    local function UrgencyLess(
        a,
        b
    )
        if a.priority
            ~= b.priority
        then
            return
                a.priority
                < b.priority
        end

        if a.sortValue
            ~= b.sortValue
        then
            return
                a.sortValue
                < b.sortValue
        end

        return
            tostring(
                a.character
                or a.title
            )
            <
            tostring(
                b.character
                or b.title
            )
    end

    table.sort(
        todo,
        function(a, b)
            local aIsCurrent =
                a.character
                and WGRDataIsCurrentCharacter
                and WGRDataIsCurrentCharacter(
                    a.character
                )

            local bIsCurrent =
                b.character
                and WGRDataIsCurrentCharacter
                and WGRDataIsCurrentCharacter(
                    b.character
                )

            -- Pin current-character work only for the default Urgency sort.
            -- If the user explicitly chooses Priority, Name, or another sort,
            -- honor that ordering exactly and do not override it.
            local currentSort =
                WarboundGearRouterDB
                and WarboundGearRouterDB.todoSortMode
                or "URGENCY"

            if currentSort == "URGENCY"
                and aIsCurrent ~= bIsCurrent
            then
                return aIsCurrent
            end

            if sortMode
                == "URGENCY"
            then
                return UrgencyLess(
                    a,
                    b
                )
            end

            local aName =
                string.lower(
                    tostring(
                        a.character
                        or ""
                    )
                )

            local bName =
                string.lower(
                    tostring(
                        b.character
                        or ""
                    )
                )

            if sortMode
                == "PRIORITY"
            then
                local aPriority =
                    priority[aName]
                    or 9999

                local bPriority =
                    priority[bName]
                    or 9999

                if aPriority
                    ~= bPriority
                then
                    return
                        aPriority
                        < bPriority
                end
            elseif aName
                ~= bName
            then
                return
                    aName
                    < bName
            end

            if aName
                ~= bName
            then
                return
                    aName
                    < bName
            end

            -- Within each character, preserve the existing urgency order.
            return UrgencyLess(
                a,
                b
            )
        
        end
    )

    return todo
end

function WGRDismissTodoEntry(
    entry
)
    if not entry
        or not entry.dismissKey
    then
        return
    end

    InitializeDatabase()

    WarboundGearRouterDB.todoDismissals[
        entry.dismissKey
    ] = {
        timestamp =
            time(),
        title =
            entry.title,
        kind =
            entry.kind,
    }

    WGRAddRecentActivity(
        tostring(
            entry.title
            or "To Do"
        )
        .. " reminder was manually dismissed.",
        "TODO_DISMISSED"
    )

    WGRRefreshTodoPage()
end

function WGRUpdateGearTodoSnapshot(
    characterName,
    bagSendCount,
    warbankCount,
    warbankObserved,
    personalBankSendCount,
    bagWarbandOnlyCount,
    personalBankWarbandOnlyCount
)
    InitializeDatabase()

    WarboundGearRouterDB.todoScanSerial =
        (
            WarboundGearRouterDB.todoScanSerial
            or 0
        )
        + 1

    local scanID =
        WarboundGearRouterDB.todoScanSerial

    if characterName then
        local key =
            WGRDataGetCanonicalCharacterKey
            and WGRDataGetCanonicalCharacterKey(characterName)
            or string.lower(tostring(characterName))

        local previous = nil
        if WGRDataGetCharacterMapValue then
            previous = WGRDataGetCharacterMapValue(
                WarboundGearRouterDB.todoGearSnapshots,
                characterName,
                true
            )
        else
            previous = WarboundGearRouterDB.todoGearSnapshots[key]
        end
        previous = previous or {}

        -- MailRuntime refreshes only carried BAG outgoing gear. When it does
        -- not provide a PBK value, retain the last PBK count observed by the
        -- Gear Finder/PBK scan instead of silently erasing that work.
        local pbkCount
        if personalBankSendCount ~= nil then
            pbkCount =
                tonumber(
                    personalBankSendCount
                )
                or 0
        else
            pbkCount =
                tonumber(
                    previous.personalBankSendCount
                )
                or 0
        end

        local bagCount =
            tonumber(
                bagSendCount
            )
            or 0

        local bagWbkOnly
        if bagWarbandOnlyCount ~= nil then
            bagWbkOnly = tonumber(bagWarbandOnlyCount) or 0
        else
            bagWbkOnly = tonumber(previous.bagWarbandOnlyCount) or 0
        end

        local pbkWbkOnly
        if personalBankWarbandOnlyCount ~= nil then
            pbkWbkOnly = tonumber(personalBankWarbandOnlyCount) or 0
        else
            pbkWbkOnly = tonumber(previous.personalBankWarbandOnlyCount) or 0
        end

        local snapshot = {
            name = characterName,
            bagSendCount = bagCount,
            personalBankSendCount = pbkCount,
            bagWarbandOnlyCount = bagWbkOnly,
            personalBankWarbandOnlyCount = pbkWbkOnly,
            sendCount = bagCount + pbkCount + bagWbkOnly + pbkWbkOnly,
            scanID = scanID,
            updated = time(),
        }

        if WGRDataSetCharacterMapValue then
            WGRDataSetCharacterMapValue(
                WarboundGearRouterDB.todoGearSnapshots,
                characterName,
                snapshot
            )
        else
            WarboundGearRouterDB.todoGearSnapshots[key] = snapshot
        end
    end

    if warbankObserved then
        WarboundGearRouterDB.todoWarbankSnapshot = {
            sendCount =
                tonumber(warbankCount)
                or 0,
            scanID =
                scanID,
            updated =
                time(),
        }
    end

    WGRRefreshTodoPage()
end

function WGRMailShowLoginReminder()
    if WGRMailTracker.loginReminderShown then
        return
    end

    WGRMailTracker.loginReminderShown =
        true

    local list =
        WGRMailGetTrackedList()

    if #list == 0 then
        return
    end

    local currentName =
        UnitName(
            "player"
        )

    local currentEntry =
        nil

    local urgent = {}

    for _, entry
        in ipairs(list)
    do
        local dismissKey =
            "MAIL:"
            .. string.lower(
                tostring(entry.name)
            )
            .. ":"
            .. WGRTodoLatestMailSendToken(
                entry.name
            )

        local dismissed =
            WGRTodoIsDismissed(
                dismissKey
            )

        -- Login chat/popup reminders must honor the same per-send dismissal
        -- token as the To Do page.  Otherwise a snoozed/handled mail task can
        -- disappear from To Do while still announcing "alt gear waiting"
        -- on every login. A later WBGR send changes the token and therefore
        -- becomes eligible for reminders again.
        if not dismissed then
            if (
                WGRDataIsCurrentCharacter
                and WGRDataIsCurrentCharacter(entry.name)
            )
                or (
                    currentName
                    and string.lower(tostring(entry.name))
                        == string.lower(tostring(currentName))
                )
            then
                currentEntry =
                    entry
            end

            if entry.remaining
                <= WGR_MAIL_YELLOW
            then
                table.insert(
                    urgent,
                    entry
                )
            end
        end
    end

    if currentEntry then
        local remainingText =
            WGRMailFormatRemaining(
                currentEntry.remaining
            )

        -- Login reminders are represented by To Do and the optional WBGR popup.
        -- Do not also duplicate them into chat.
    end

    if not currentEntry
        and #urgent == 0
    then
        return
    end

    if WarboundGearRouterDB.interface
        and WarboundGearRouterDB.interface.mailReminderPopups
            == false
    then
        return
    end

    local popupList =
        {}

    if #urgent > 0 then
        popupList =
            urgent
    elseif currentEntry then
        popupList = {
            currentEntry
        }
    end

    StaticPopupDialogs[
        "WGR_MAIL_REMINDER"
    ] = {
        text =
            "WBGR Mail Reminder\n\n%s",
        button1 =
            OKAY,
        timeout =
            0,
        whileDead =
            true,
        hideOnEscape =
            true,
        preferredIndex =
            3,
    }

    StaticPopup_Show(
        "WGR_MAIL_REMINDER",
        WGRMailReminderText(
            popupList
        )
    )
end

local function WGRShowMainTab(
    tabKey,
    skipRemember,
    skipContentRefresh
)
    local frame =
        WGRMailTracker.frame

    if not frame then
        return
    end

    tabKey =
        tabKey
        or "MAIL"

    WGRMainActiveTab =
        tabKey

    if not skipRemember
        and WarboundGearRouterDB
        and WarboundGearRouterDB.interface
    then
        WarboundGearRouterDB.interface.lastMainTab =
            tabKey
    end

    -- v0.73ab: When switching into To Do while the main window is already
    -- visible, mailPage:SetShown(true) fires the page's OnShow handler,
    -- which performs the full To Do rebuild. Remember the pre-switch state
    -- so we do not immediately perform the same rebuild a second time below.
    local mainWindowWasShown = frame:IsShown()
    local mailPageWasShown = frame.mailPage:IsShown()

    frame.mailPage:SetShown(
        tabKey == "MAIL"
    )

    frame.gearFinderPage:SetShown(
        tabKey == "GEAR_FINDER"
    )

    frame.rosterPage:SetShown(
        tabKey == "ROSTER"
    )

    frame.settingsPage:SetShown(
        tabKey == "SETTINGS"
    )

    frame.aboutPage:SetShown(
        tabKey == "ABOUT"
    )

    for key, tab
        in pairs(
            frame.tabs
        )
    do
        if key == tabKey then
            tab:Disable()

            tab:SetBackdropColor(
                0.16,
                0.16,
                0.16,
                1.00
            )

            if tab.label then
                tab.label:SetTextColor(
                    1.00,
                    0.82,
                    0.00
                )
            end
        else
            tab:Enable()

            tab:SetBackdropColor(
                0.04,
                0.04,
                0.04,
                0.92
            )

            if tab.label then
                tab.label:SetTextColor(
                    0.78,
                    0.78,
                    0.78
                )
            end
        end
    end

    if tabKey == "MAIL" then
        -- v0.73as: selecting the preferred opening page happens while the
        -- parent window is still hidden. Never rebuild To Do synchronously
        -- inside the click that opens WBGR. A visible MAIL transition owns
        -- its deferred dirty refresh through mailPage OnShow. Same-page
        -- explicit callers still retain the mature immediate refresh path.
        if not skipContentRefresh and mainWindowWasShown and mailPageWasShown then
            WGRMailUpdateTrackerFrame()
        end

    elseif tabKey == "GEAR_FINDER" then
        -- Gear Finder's page OnShow / active sub-view owns its refresh. The
        -- old direct call here meant opening Gather/Search first paid for a
        -- full Recommendations scan and then its own locator work.

    elseif tabKey == "ROSTER" then
        if not skipContentRefresh and frame.UpdateRoster then
            frame.UpdateRoster()
        end

    elseif tabKey == "SETTINGS" then
        if frame.UpdateGlobalWeaponOverrideHelp then
            frame.UpdateGlobalWeaponOverrideHelp()
        end
    end
end

WGRMailUpdateTrackerFrame =
    function()
        WGRRefreshTodoPage()
    end

if not StaticPopupDialogs["WGR_CONFIRM_RESET_ALL_SPEC_MODES"] then
    StaticPopupDialogs["WGR_CONFIRM_RESET_ALL_SPEC_MODES"] = {
        text =
            "Reset all character Spec Modes to Default?\n\nThis removes every per-character Spec Mode override. All characters will follow the Default Spec Mode selected in Settings > Routing. Custom spec selections are not deleted.",
        button1 = "Reset Specs",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                InitializeDatabase()

                for key, override
                    in pairs(WarboundGearRouterDB.characterOverrides)
                do
                    if type(override) == "table" then
                        override.specMode = nil

                        if not next(override) then
                            WarboundGearRouterDB.characterOverrides[key] = nil
                        end
                    end
                end

                if data
                    and data.frame
                    and data.frame.UpdateRoster
                then
                    data.frame.UpdateRoster()
                end

                print(
                    "|cff00ff00WBGR:|r All character Spec Modes reset to Default."
                )
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_UNDERMAX_ALL_SPECS"] then
    StaticPopupDialogs["WGR_CONFIRM_UNDERMAX_ALL_SPECS"] = {
        text =
            "Set every under-max character to All Specs?\n\nThis will replace each under-max character's current per-character Spec Mode choice, including Current or Custom, with All Specs. Custom spec selections are not deleted, but will not be used unless that character is later changed back to Custom.",
        button1 = "Set to All Specs",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                InitializeDatabase()

                local changed = 0

                for _, characterName
                    in ipairs(GetRoutingPriority())
                do
                    local character =
                        FindCharacterByName(characterName)

                    local level =
                        character
                        and WGRDataGetCharacterLevel(character)
                        or 0

                    if level > 0
                        and level < WGR_MAX_LEVEL
                    then
                        WGRSetCharacterSpecMode(
                            characterName,
                            "ALL"
                        )

                        changed =
                            changed + 1
                    end
                end

                if data
                    and data.frame
                    and data.frame.UpdateRoster
                then
                    data.frame.UpdateRoster()
                end

                print(
                    "|cff00ff00WBGR:|r "
                    .. tostring(changed)
                    .. " under-max character Spec Modes set to All Specs."
                )
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_RESET_ALL_WEAPONS"] then
    StaticPopupDialogs["WGR_CONFIRM_RESET_ALL_WEAPONS"] = {
        text =
            "Reset all character Weapon Eligibility settings to Default?\n\nThis removes every per-character Weapons mode override. All characters will follow the Default Weapon Eligibility selected in Settings > Routing. Custom per-spec weapon selections are not deleted.",
        button1 = "Reset Weapons",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                InitializeDatabase()
                WarboundGearRouterDB.weaponModes = {}

                if data
                    and data.frame
                    and data.frame.UpdateRoster
                then
                    data.frame.UpdateRoster()
                end

                if data
                    and data.frame
                    and data.frame.UpdateGlobalWeaponOverrideHelp
                then
                    data.frame.UpdateGlobalWeaponOverrideHelp()
                end

                RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()

                print(
                    "|cff00ff00WBGR:|r All character Weapon Eligibility settings reset to Default."
                )
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_RESET_CHARACTER_THRESHOLDS"] then
    StaticPopupDialogs["WGR_CONFIRM_RESET_CHARACTER_THRESHOLDS"] = {
        text =
            "Reset all character iLvl upgrade thresholds to Default?\n\nThis clears only character-specific threshold overrides. All characters will use the Default iLvl Upgrade Threshold. Spec Mode and all other character settings are unchanged.",
        button1 = "Reset Thresholds",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                InitializeDatabase()

                for _, override
                    in pairs(
                        WarboundGearRouterDB.characterOverrides
                    )
                do
                    if type(override) == "table" then
                        override.upgradeThreshold =
                            nil
                    end
                end

                if data
                    and data.frame
                    and data.frame.UpdateRoster
                then
                    data.frame.UpdateRoster()
                end

                print(
                    "|cff00ff00WBGR:|r All character iLvl upgrade thresholds reset to Default."
                )
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_SET_PRIORITY_FROM_VIEW"] then
    StaticPopupDialogs["WGR_CONFIRM_SET_PRIORITY_FROM_VIEW"] = {
        text =
            "Set routing priority from the current roster view?\n\nThis will replace the full routing priority with the order currently displayed. WBGR will save your current priority first so Restore Previous can undo this change.",
        button1 = "Set Priority",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                if not data
                    or type(data.view) ~= "table"
                    or #data.view == 0
                then
                    return
                end

                WGRSavePriorityBackup(
                    "Priority before Set From Current View"
                )

                WarboundGearRouterDB.routingPriority =
                    WGRCopyList(
                        data.view
                    )

                -- The displayed order is now the routing priority.
                -- Return to Priority / Ascending so the result is explicit
                -- rather than leaving a stale secondary-sort label active.
                WarboundGearRouterDB.interface.rosterViewSort =
                    "PRIORITY"

                WarboundGearRouterDB.interface.rosterSortDirections.PRIORITY =
                    "ASC"

                if data.updateViewDropdown then
                    data.updateViewDropdown()
                end

                if data.updateDirectionDropdown then
                    data.updateDirectionDropdown()
                end

                if data.frame
                    and data.frame.UpdateRoster
                then
                    data.frame.UpdateRoster()
                end

                WGRMailUpdateTrackerFrame()

                print(
                    "|cff00ff00WBGR:|r Routing priority set from the current roster view."
                )
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_RESTORE_PRIORITY"] then
    StaticPopupDialogs["WGR_CONFIRM_RESTORE_PRIORITY"] = {
        text =
            "Restore the previous routing priority?\n\nYour current routing order will be replaced. WBGR will keep the current order as the new backup so you can restore again if needed.",
        button1 = "Restore",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                if WGRRestorePriorityBackup() then
                    if data
                        and data.frame
                        and data.frame.UpdateRoster
                    then
                        data.frame.UpdateRoster()
                    end

                    WGRMailUpdateTrackerFrame()

                    print(
                        "|cff00ff00WBGR:|r Previous routing priority restored."
                    )
                end
            end,
    }
end

if not StaticPopupDialogs["WGR_CONFIRM_REMOVE_CHARACTER"] then
    StaticPopupDialogs["WGR_CONFIRM_REMOVE_CHARACTER"] = {
        text =
            "Remove %s from Warbound Gear Router?\n\nThis removes the character from WBGR only. It does not delete the WoW character. You can restore the character later from the Roster page.",
        button1 = "Remove",
        button2 = "Cancel",
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
        OnAccept =
            function(self, data)
                if not data
                    or not data.characterName
                then
                    return
                end

                if WGRRemoveCharacter(
                    data.characterName
                )
                then
                    if data.frame
                        and data.frame.UpdateRoster
                    then
                        data.frame.UpdateRoster()
                    end

                    if data.frame
                        and data.frame.UpdateRemovedCharacters
                    then
                        data.frame.UpdateRemovedCharacters()
                    end

                    WGRMailUpdateTrackerFrame()

                    print(
                        "|cff00ff00WBGR:|r "
                        .. data.characterName
                        .. " removed from the WBGR roster."
                    )
                end
            end,
    }
end

-- ============================================================
-- ROSTER HELD-GEAR UI HELPERS
-- Kept outside WGRMailCreateTrackerFrame to avoid WoW Lua's
-- 200-local-variable compiler limit in that large UI function.
-- ============================================================

local function WGRRosterWarbandHeldGearSummary()
    local getter = _G.WGRGetWarbandHeldGearSummary
    if type(getter) ~= "function" then return nil end
    local ok, summary = pcall(getter)
    if not ok then return nil end
    return summary
end

-- Roster-only display fitting. Keep canonical/state identity untouched; this
-- helper shortens only the visible character-name portion when an off-realm
-- suffix would overflow the roster name column.
function WGRRosterSetFittedCharacterDisplayName(fontString, identity)
    if not fontString then
        return
    end

    local displayName = tostring(
        WGRDataFormatCharacterDisplayName
        and WGRDataFormatCharacterDisplayName(identity)
        or identity
        or ""
    )

    fontString:SetText(displayName)

    local maxWidth = tonumber(fontString:GetWidth()) or 100
    if fontString:GetStringWidth() <= maxWidth then
        return
    end

    local characterPart, realmSuffix = displayName:match("^(.-)(%-[^%-]+)$")
    if not characterPart then
        characterPart = displayName
        realmSuffix = ""
    end

    local function RemoveLastUTF8Character(text)
        local byteIndex = #text
        while byteIndex > 1 do
            local byteValue = text:byte(byteIndex)
            if not byteValue or byteValue < 128 or byteValue >= 192 then
                break
            end
            byteIndex = byteIndex - 1
        end
        return text:sub(1, byteIndex - 1)
    end

    while characterPart ~= "" do
        characterPart = RemoveLastUTF8Character(characterPart)
        fontString:SetText(characterPart .. "…" .. realmSuffix)
        if fontString:GetStringWidth() <= maxWidth then
            return
        end
    end

    fontString:SetText("…" .. realmSuffix)
end

local function WGRRosterHeldGearSummary(
    characterName
)
    local getter =
        _G.WGRGetHeldGearSummary

    if type(getter) ~= "function" then
        return nil
    end

    local ok,
          summary =
        pcall(
            getter,
            characterName
        )

    if not ok then
        return nil
    end

    return summary
end


local WGRHeldGearArmorOrder = {
    "Cloth",
    "Leather",
    "Mail",
    "Plate",
}

local WGRHeldGearAccessoryOrder = {
    "Cloaks",
    "Necks",
    "Rings",
}

local WGRHeldGearWeaponOrder = {
    "2H Strength",
    "2H Agility",
    "2H Intellect",
    "2H Hybrid",
    "2H Other",
    "1H Strength",
    "1H Agility",
    "Agility Daggers",
    "1H Intellect",
    "1H Hybrid",
    "1H Other",
    "Warglaives",
    "Shields",
    "Off-Hands",
    "Ranged",
    "Other Weapons",
}

local function WGRHeldGearAgeText(
    timestamp
)
    timestamp =
        tonumber(timestamp)

    if not timestamp
        or timestamp <= 0
    then
        return "not scanned yet"
    end

    local age =
        math.max(
            0,
            time() - timestamp
        )

    if age < 60 then
        return "just now"
    end

    if age < 3600 then
        return
            tostring(
                math.floor(
                    age / 60
                )
            )
            .. "m ago"
    end

    if age < 86400 then
        return
            tostring(
                math.floor(
                    age / 3600
                )
            )
            .. "h ago"
    end

    return
        tostring(
            math.floor(
                age / 86400
            )
        )
        .. "d ago"
end

local function WGRHeldGearBuildTree(
    summary
)
    local tree = {
        Armor = {},
        Accessories = {},
        Trinkets = {},
        Weapons = {},
    }

    for key, count
        in pairs(
            summary.entries
            or {}
        )
    do
        local section,
              category,
              subtype =
            strsplit(
                "\031",
                key
            )

        if section
            and category
        then
            tree[section] =
                tree[section]
                or {}

            if section
                == "Weapons"
            then
                tree.Weapons[category] =
                    tree.Weapons[category]
                    or {
                        total = 0,
                        subtypes = {},
                    }

                local record =
                    tree.Weapons[
                        category
                    ]

                record.total =
                    record.total
                    + count

                if subtype
                    and subtype ~= ""
                then
                    record.subtypes[subtype] =
                        (
                            record.subtypes[
                                subtype
                            ]
                            or 0
                        )
                        + count
                end
            else
                tree[section][category] =
                    (
                        tree[section][category]
                        or 0
                    )
                    + count
            end
        end
    end

    return tree
end

local function WGRShowHeldGearTooltip(
    owner,
    characterName,
    suppliedSummary
)
    if not GameTooltip then
        return
    end

    local summary =
        suppliedSummary
        or WGRRosterHeldGearSummary(
            characterName
        )

    if not summary
        or (
            tonumber(
                summary.total
            )
            or 0
        ) <= 0
    then
        return
    end

    GameTooltip:SetOwner(
        owner,
        "ANCHOR_RIGHT"
    )

    GameTooltip:AddLine(
        tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName)
            .. " — Stored WBGR Gear",
        1.00,
        0.82,
        0.00
    )

    GameTooltip:AddDoubleLine(
        "Total",
        tostring(
            summary.total
        ),
        0.85, 0.85, 0.85,
        1.00, 1.00, 1.00
    )

    if summary.warband ~= nil then
        GameTooltip:AddDoubleLine(
            "Warband Bank",
            tostring(summary.warband or 0),
            0.75, 0.75, 0.75,
            1.00, 1.00, 1.00
        )
    else
        GameTooltip:AddDoubleLine(
            "Bags",
            tostring(summary.bags or 0),
            0.75, 0.75, 0.75,
            1.00, 1.00, 1.00
        )
        GameTooltip:AddDoubleLine(
            "Personal Bank",
            tostring(summary.bank or 0),
            0.75, 0.75, 0.75,
            1.00, 1.00, 1.00
        )
        GameTooltip:AddDoubleLine(
            "Mail",
            tostring(summary.mail or 0),
            0.75, 0.75, 0.75,
            1.00, 1.00, 1.00
        )
    end

    local tree =
        WGRHeldGearBuildTree(
            summary
        )

    local function AddSectionTitle(
        text
    )
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(
            text,
            0.45,
            0.85,
            1.00
        )
    end

    local armorShown = false

    for _, label
        in ipairs(
            WGRHeldGearArmorOrder
        )
    do
        local count =
            tree.Armor[label]
            or 0

        if count > 0 then
            if not armorShown then
                AddSectionTitle(
                    "Armor"
                )
                armorShown = true
            end

            GameTooltip:AddDoubleLine(
                label,
                tostring(count),
                0.82, 0.82, 0.82,
                1.00, 1.00, 1.00
            )
        end
    end

    local accessoriesShown =
        false

    for _, label
        in ipairs(
            WGRHeldGearAccessoryOrder
        )
    do
        local count =
            tree.Accessories[
                label
            ]
            or 0

        if count > 0 then
            if not accessoriesShown then
                AddSectionTitle(
                    "Accessories"
                )
                accessoriesShown =
                    true
            end

            GameTooltip:AddDoubleLine(
                label,
                tostring(count),
                0.82, 0.82, 0.82,
                1.00, 1.00, 1.00
            )
        end
    end

    local trinketKeys = {}

    for label, count
        in pairs(
            tree.Trinkets
        )
    do
        if count > 0 then
            trinketKeys[
                #trinketKeys + 1
            ] =
                label
        end
    end

    table.sort(
        trinketKeys
    )

    if #trinketKeys > 0 then
        if not accessoriesShown then
            AddSectionTitle(
                "Accessories"
            )
            accessoriesShown =
                true
        end

        local trinketTotal = 0

        for _, label
            in ipairs(
                trinketKeys
            )
        do
            trinketTotal =
                trinketTotal
                + (
                    tree.Trinkets[
                        label
                    ]
                    or 0
                )
        end

        GameTooltip:AddDoubleLine(
            "Trinkets",
            tostring(
                trinketTotal
            ),
            0.82, 0.82, 0.82,
            1.00, 1.00, 1.00
        )

        for _, label
            in ipairs(
                trinketKeys
            )
        do
            GameTooltip:AddDoubleLine(
                "  " .. label,
                tostring(
                    tree.Trinkets[
                        label
                    ]
                ),
                0.68, 0.68, 0.68,
                0.92, 0.92, 0.92
            )
        end
    end

    local weaponShown =
        false

    for _, bucket
        in ipairs(
            WGRHeldGearWeaponOrder
        )
    do
        local record =
            tree.Weapons[
                bucket
            ]

        if record
            and record.total > 0
        then
            if not weaponShown then
                AddSectionTitle(
                    "Weapons"
                )
                weaponShown =
                    true
            end

            GameTooltip:AddDoubleLine(
                bucket,
                tostring(
                    record.total
                ),
                0.82, 0.82, 0.82,
                1.00, 1.00, 1.00
            )

            local subtypeNames = {}

            for subtype, count
                in pairs(
                    record.subtypes
                )
            do
                if count > 0 then
                    subtypeNames[
                        #subtypeNames + 1
                    ] =
                        subtype
                end
            end

            table.sort(
                subtypeNames
            )

            if #subtypeNames > 1
                or (
                    #subtypeNames == 1
                    and subtypeNames[1]
                        ~= bucket
                )
            then
                for _, subtype
                    in ipairs(
                        subtypeNames
                    )
                do
                    GameTooltip:AddDoubleLine(
                        "  " .. subtype,
                        tostring(
                            record.subtypes[
                                subtype
                            ]
                        ),
                        0.68, 0.68, 0.68,
                        0.92, 0.92, 0.92
                    )
                end
            end
        end
    end

    GameTooltip:AddLine(" ")

    if summary.warband ~= nil then
        GameTooltip:AddLine(
            "Warband Bank scanned: "
                .. WGRHeldGearAgeText(summary.warbandScanned),
            0.55, 0.55, 0.55
        )
    else
        GameTooltip:AddLine(
            "Bags scanned: "
                .. WGRHeldGearAgeText(summary.bagsScanned),
            0.55, 0.55, 0.55
        )
        GameTooltip:AddLine(
            "Personal Bank scanned: "
                .. WGRHeldGearAgeText(summary.bankScanned),
            0.55, 0.55, 0.55
        )
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(
        tostring(characterName) == "Warband Bank"
            and "Click to view the Warband Bank in Gear Search."
            or "Click to view this character in Gear Search.",
        0.45, 0.85, 1.00
    )

    GameTooltip:Show()
end


local function WGRBuildAboutSubtabs(
    aboutPage,
    aboutDescription
)
    local aboutTabs = {}

    local function CreateAboutTab(
        key,
        label,
        x
    )
        local button =
            CreateFrame(
                "Button",
                nil,
                aboutPage,
                "BackdropTemplate"
            )

        button:SetSize(
            160,
            26
        )

        button:SetBackdrop(
            {
                bgFile =
                    "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile =
                    "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true,
                tileSize = 16,
                edgeSize = 9,
                insets = {
                    left = 3,
                    right = 3,
                    top = 3,
                    bottom = 3,
                },
            }
        )

        button:SetBackdropColor(
            0.04,
            0.04,
            0.04,
            0.92
        )

        button:SetPoint(
            "TOPLEFT",
            aboutDescription,
            "BOTTOMLEFT",
            x,
            -18
        )

        button.label =
            button:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )
        button.label:SetPoint(
            "CENTER",
            button,
            "CENTER",
            0,
            0
        )
        button.label:SetText(
            label
        )

        button:SetScript(
            "OnEnter",
            function(self)
                if not self.selected then
                    self:SetBackdropColor(
                        0.12,
                        0.12,
                        0.12,
                        0.96
                    )
                end
            end
        )

        button:SetScript(
            "OnLeave",
            function(self)
                if not self.selected then
                    self:SetBackdropColor(
                        0.04,
                        0.04,
                        0.04,
                        0.92
                    )
                end
            end
        )

        aboutTabs[key] =
            button

        return button
    end

    local gettingStartedTab =
        CreateAboutTab(
            "GETTING_STARTED",
            "Getting Started",
            0
        )

    local routingHelpTab =
        CreateAboutTab(
            "ROUTING_HELP",
            "How Routing Works",
            170
        )

    local faqTab =
        CreateAboutTab(
            "FAQ",
            "Help & FAQ",
            340
        )

    local gearTab =
        CreateAboutTab(
            "GEAR",
            "Gear Reference",
            510
        )

    local commandsTab =
        CreateAboutTab(
            "COMMANDS",
            "Useful Commands",
            680
        )

    -- Release highlights are available only when explicitly opened from About.
    -- Keep existing five About subtabs and their documentation untouched.
    local whatsNewPanel = WGRCreateWhatsNewPanel(
        aboutPage, aboutDescription,
        function(view)
            local frame = WGRMailTracker.frame
            WGRShowMainTab("GEAR_FINDER")
            if frame and frame.ShowGearFinderView then frame.ShowGearFinderView(view) end
        end,
        function()
            local frame = WGRMailTracker.frame
            WGRShowMainTab("SETTINGS")
            if frame and frame.ShowSettingsTab then frame.ShowSettingsTab("INTERFACE") end
        end,
        function()
            WGRShowMainTab("ROSTER")
        end
    )

    local commandsPanel =
        CreateFrame(
            "Frame",
            nil,
            aboutPage
        )

    commandsPanel:SetPoint(
        "TOPLEFT",
        aboutDescription,
        "BOTTOMLEFT",
        0,
        -58
    )
    commandsPanel:SetPoint(
        "BOTTOMRIGHT",
        aboutPage,
        "BOTTOMRIGHT",
        -28,
        18
    )

    local commandsTitle =
        commandsPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )
    commandsTitle:SetPoint(
        "TOPLEFT",
        0,
        0
    )
    commandsTitle:SetText(
        "Useful Commands"
    )

    local commandsScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            commandsPanel,
            "UIPanelScrollFrameTemplate"
        )
    commandsScroll:SetPoint(
        "TOPLEFT",
        commandsTitle,
        "BOTTOMLEFT",
        0,
        -10
    )
    commandsScroll:SetPoint(
        "BOTTOMRIGHT",
        commandsPanel,
        "BOTTOMRIGHT",
        -28,
        0
    )

    local commandsContent =
        CreateFrame(
            "Frame",
            nil,
            commandsScroll
        )
    commandsContent:SetWidth(
        1260
    )
    commandsScroll:SetScrollChild(
        commandsContent
    )

    -- The same entries are used by /wbgr help and this panel.
    local commands = WGRPublicCommandHelp or {}

    for i, command in ipairs(commands) do
        local commandText =
            commandsContent:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )
        commandText:SetPoint(
            "TOPLEFT",
            0,
            -((i - 1) * 24)
        )
        commandText:SetWidth(
            210
        )
        commandText:SetJustifyH(
            "LEFT"
        )
        commandText:SetText(
            command[1]
        )

        local description =
            commandsContent:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlight"
            )
        description:SetPoint(
            "TOPLEFT",
            225,
            -((i - 1) * 24)
        )
        description:SetWidth(
            900
        )
        description:SetJustifyH(
            "LEFT"
        )
        description:SetText(
            command[2]
        )
    end

    commandsContent:SetHeight(
        math.max(
            1,
            (#commands * 24)
        )
    )

    local gearPanel =
        CreateFrame(
            "Frame",
            nil,
            aboutPage
        )

    gearPanel:SetPoint(
        "TOPLEFT",
        aboutDescription,
        "BOTTOMLEFT",
        0,
        -58
    )
    gearPanel:SetPoint(
        "BOTTOMRIGHT",
        aboutPage,
        "BOTTOMRIGHT",
        -20,
        14
    )

    local gearScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            gearPanel,
            "UIPanelScrollFrameTemplate"
        )
    gearScroll:SetPoint(
        "TOPLEFT",
        0,
        -32
    )
    gearScroll:SetPoint(
        "BOTTOMRIGHT",
        -28,
        0
    )

    local gearContent =
        CreateFrame(
            "Frame",
            nil,
            gearScroll
        )
    gearContent:SetWidth(
        1260
    )
    gearContent:SetHeight(
        1
    )
    gearScroll:SetScrollChild(
        gearContent
    )

    local gearReference = {
        {
            class = "Death Knight",
            specs = {
                {"Blood","Plate","Tank",{"2H Str: Axe/Mace/Sword/Polearm"}},
                {"Frost","Plate","DPS / Physical DPS",{"2H Str: Axe/Mace/Sword/Polearm","Dual 1H Str: Axe/Mace/Sword"}},
                {"Unholy","Plate","DPS / Physical DPS",{"2H Str: Axe/Mace/Sword/Polearm"}},
            },
        },
        {
            class = "Demon Hunter",
            specs = {
                {"Devourer","Leather","DPS / Caster DPS",{"Dual 1H Int: Warglaive/Axe/Dagger/Fist/Sword"}},
                {"Havoc","Leather","DPS / Physical DPS",{"Dual 1H Agil: Warglaive/Axe/Fist/Sword"}},
                {"Vengeance","Leather","Tank",{"Dual 1H Agil: Warglaive/Axe/Fist/Sword"}},
            },
        },
        {
            class = "Druid",
            specs = {
                {"Balance","Leather","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Mace + Off-hand"}},
                {"Feral","Leather","DPS / Physical DPS",{"2H Agil: Staff/Polearm"}},
                {"Guardian","Leather","Tank",{"2H Agil: Staff/Polearm"}},
                {"Restoration","Leather","Healer",{"2H Int: Staff","1H Int: Dagger/Mace + Off-hand"}},
            },
        },
        {
            class = "Evoker",
            specs = {
                {"Augmentation","Mail","DPS / Caster DPS",{"2H Int: Staff","1H Int: Axe/Dagger/Mace/Sword + Off-hand"}},
                {"Devastation","Mail","DPS / Caster DPS",{"2H Int: Staff","1H Int: Axe/Dagger/Mace/Sword + Off-hand"}},
                {"Preservation","Mail","Healer",{"2H Int: Staff","1H Int: Axe/Dagger/Mace/Sword + Off-hand"}},
            },
        },
        {
            class = "Hunter",
            specs = {
                {"Beast Mastery","Mail","DPS / Physical DPS",{"Ranged: Bow/Crossbow/Gun"}},
                {"Marksmanship","Mail","DPS / Physical DPS",{"Ranged: Bow/Crossbow/Gun"}},
                {"Survival","Mail","DPS / Physical DPS",{"2H Agil: Staff/Polearm","Dual 1H Agil: Axe/Sword/Dagger"}},
            },
        },
        {
            class = "Mage",
            specs = {
                {"Arcane","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
                {"Fire","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
                {"Frost","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
            },
        },
        {
            class = "Monk",
            specs = {
                {"Brewmaster","Leather","Tank",{"2H Agil: Staff/Polearm","Dual 1H Agil: Axe/Mace/Sword/Fist"}},
                {"Mistweaver","Leather","Healer",{"2H Int: Staff","1H Int: Axe/Mace/Sword + Off-hand"}},
                {"Windwalker","Leather","DPS / Physical DPS",{"2H Agil: Staff/Polearm","Dual 1H Agil: Axe/Mace/Sword/Fist"}},
            },
        },
        {
            class = "Paladin",
            specs = {
                {"Holy","Plate","Healer",{"1H Int: Axe/Mace/Sword + Shield"}},
                {"Protection","Plate","Tank",{"1H Str: Axe/Mace/Sword + Shield"}},
                {"Retribution","Plate","DPS / Physical DPS",{"2H Str: Axe/Mace/Sword/Polearm"}},
            },
        },
        {
            class = "Priest",
            specs = {
                {"Discipline","Cloth","Healer",{"2H Int: Staff","1H Int: Dagger/Mace/Wand + Off-hand"}},
                {"Holy","Cloth","Healer",{"2H Int: Staff","1H Int: Dagger/Mace/Wand + Off-hand"}},
                {"Shadow","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Mace/Wand + Off-hand"}},
            },
        },
        {
            class = "Rogue",
            specs = {
                {"Assassination","Leather","DPS / Physical DPS",{"Agility Daggers: Dagger"}},
                {"Outlaw","Leather","DPS / Physical DPS",{"Dual 1H Agil: Axe/Mace/Sword/Fist/Dagger"}},
                {"Subtlety","Leather","DPS / Physical DPS",{"Agility Daggers: Dagger"}},
            },
        },
        {
            class = "Shaman",
            specs = {
                {"Elemental","Mail","DPS / Caster DPS",{"2H Int: Staff","1H Int: Axe/Dagger/Mace + Shield"}},
                {"Enhancement","Mail","DPS / Physical DPS",{"Dual 1H Agil: Axe/Mace/Fist"}},
                {"Restoration","Mail","Healer",{"2H Int: Staff","1H Int: Axe/Dagger/Mace + Shield"}},
            },
        },
        {
            class = "Warlock",
            specs = {
                {"Affliction","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
                {"Demonology","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
                {"Destruction","Cloth","DPS / Caster DPS",{"2H Int: Staff","1H Int: Dagger/Sword/Wand + Off-hand"}},
            },
        },
        {
            class = "Warrior",
            specs = {
                {"Arms","Plate","DPS / Physical DPS",{"2H Str: Axe/Mace/Sword/Polearm"}},
                {"Fury","Plate","DPS / Physical DPS",{"Dual 2H Str: Axe/Mace/Sword/Polearm","Dual 1H Str: Axe/Mace/Sword"}},
                {"Protection","Plate","Tank",{"1H Str: Axe/Mace/Sword + Shield"}},
            },
        },
    }

    local y =
        0

    local function AddHeader(
        text,
        x,
        width
    )
        local fs =
            gearPanel:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )
        fs:SetPoint(
            "TOPLEFT",
            x,
            y
        )
        fs:SetWidth(
            width
        )
        fs:SetJustifyH(
            "LEFT"
        )
        fs:SetText(
            text
        )
    end

    AddHeader("Class", 0, 125)
    AddHeader("Spec", 132, 125)
    AddHeader("Role", 264, 165)
    AddHeader("Armor", 436, 70)
    AddHeader("Weapons", 514, 730)

    -- Headers stay fixed above the scroll child.
    y = 0

    for _, classInfo
        in ipairs(
            gearReference
        )
    do
        for specIndex, specInfo
            in ipairs(
                classInfo.specs
            )
        do
            local lineCount =
                math.max(
                    1,
                    #specInfo[4]
                )

            local rowHeight =
                lineCount == 1
                and 30
                or 42

            local classText =
                gearContent:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontNormal"
                )
            classText:SetPoint(
                "TOPLEFT",
                0,
                y
            )
            classText:SetWidth(
                125
            )
            classText:SetJustifyH(
                "LEFT"
            )
            classText:SetText(
                specIndex == 1
                and classInfo.class
                or ""
            )
            classText:SetTextColor(
                1.00,
                1.00,
                1.00
            )

            local specText =
                gearContent:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontNormal"
                )
            specText:SetPoint(
                "TOPLEFT",
                132,
                y
            )
            specText:SetWidth(
                125
            )
            specText:SetJustifyH(
                "LEFT"
            )
            specText:SetText(
                specInfo[1]
            )
            specText:SetTextColor(
                1.00,
                1.00,
                1.00
            )

            local roleText =
                gearContent:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontHighlight"
                )
            roleText:SetPoint(
                "TOPLEFT",
                264,
                y
            )
            roleText:SetWidth(
                165
            )
            roleText:SetJustifyH(
                "LEFT"
            )
            roleText:SetText(
                specInfo[3]
            )

            local armorText =
                gearContent:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontHighlight"
                )
            armorText:SetPoint(
                "TOPLEFT",
                436,
                y
            )
            armorText:SetWidth(
                70
            )
            armorText:SetJustifyH(
                "LEFT"
            )
            armorText:SetText(
                specInfo[2]
            )

            local weaponText =
                gearContent:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontHighlight"
                )
            weaponText:SetPoint(
                "TOPLEFT",
                514,
                y
            )
            weaponText:SetWidth(
                730
            )
            weaponText:SetJustifyH(
                "LEFT"
            )
            weaponText:SetText(
                table.concat(
                    specInfo[4],
                    "\n"
                )
            )

            y =
                y - rowHeight
        end

        y =
            y - 8
    end

    gearContent:SetHeight(
        math.abs(y)
        + 30
    )


    local function CreateHelpScrollPanel()
        local panel =
            CreateFrame(
                "Frame",
                nil,
                aboutPage
            )

        panel:SetPoint(
            "TOPLEFT",
            aboutDescription,
            "BOTTOMLEFT",
            0,
            -58
        )
        panel:SetPoint(
            "BOTTOMRIGHT",
            aboutPage,
            "BOTTOMRIGHT",
            -20,
            14
        )

        local scroll =
            CreateFrame(
                "ScrollFrame",
                nil,
                panel,
                "UIPanelScrollFrameTemplate"
            )
        scroll:SetPoint(
            "TOPLEFT",
            0,
            0
        )
        scroll:SetPoint(
            "BOTTOMRIGHT",
            -28,
            0
        )

        local content =
            CreateFrame(
                "Frame",
                nil,
                scroll
            )
        content:SetHeight(
            1
        )

        local function UpdateHelpContentWidth()
            local scrollWidth =
                scroll:GetWidth()
                or 0

            if scrollWidth > 40 then
                content:SetWidth(
                    scrollWidth - 16
                )
            end
        end

        scroll:SetScript(
            "OnSizeChanged",
            UpdateHelpContentWidth
        )

        scroll:SetScript(
            "OnShow",
            UpdateHelpContentWidth
        )

        scroll:SetScrollChild(
            content
        )

        UpdateHelpContentWidth()

        return panel, scroll, content
    end

    local function AddHelpHeading(
        content,
        text,
        y
    )
        local heading =
            content:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormalLarge"
            )
        heading:SetPoint(
            "TOPLEFT",
            0,
            y
        )
        heading:SetPoint(
            "RIGHT",
            content,
            "RIGHT",
            -8,
            0
        )
        heading:SetJustifyH(
            "LEFT"
        )
        heading:SetWordWrap(
            true
        )
        heading:SetNonSpaceWrap(
            false
        )
        heading:SetText(
            text
        )

        return heading
    end

    local function AddHelpBody(
        content,
        text,
        y,
        width
    )
        local body =
            content:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlight"
            )
        body:SetPoint(
            "TOPLEFT",
            0,
            y
        )
        body:SetPoint(
            "RIGHT",
            content,
            "RIGHT",
            -8,
            0
        )
        body:SetJustifyH(
            "LEFT"
        )
        body:SetJustifyV(
            "TOP"
        )
        body:SetWordWrap(
            true
        )
        body:SetNonSpaceWrap(
            false
        )
        body:SetText(
            text
        )

        local height =
            math.max(
                18,
                math.ceil(
                    body:GetStringHeight()
                    or 0
                )
            )

        return body, height
    end

    local function CreateHelpNavButton(
        content,
        text,
        y,
        callback
    )
        local button =
            CreateFrame(
                "Button",
                nil,
                content,
                "UIPanelButtonTemplate"
            )
        button:SetSize(
            190,
            24
        )
        button:SetPoint(
            "TOPLEFT",
            0,
            y
        )
        button:SetText(
            text
        )
        button:SetScript(
            "OnClick",
            callback
        )

        return button
    end

    local routingHelpPanel,
        routingHelpScroll,
        routingHelpContent =
            CreateHelpScrollPanel()

    local routingY = 0

    AddHelpHeading(
        routingHelpContent,
        "How Routing Works",
        routingY
    )
    routingY = routingY - 30

    local _, routingIntroHeight =
        AddHelpBody(
            routingHelpContent,
            "WBGR routes gear in a cascade. Higher-priority characters are checked first within the same routing tier.",
            routingY
        )
    routingY =
        routingY
        - routingIntroHeight
        - 18

    local function CreateInfoBox(
        parent,
        x,
        y,
        width,
        height,
        title,
        subtitle
    )
        local box =
            CreateFrame(
                "Frame",
                nil,
                parent,
                "BackdropTemplate"
            )

        box:SetSize(
            width,
            height
        )
        box:SetPoint(
            "TOPLEFT",
            parent,
            "TOPLEFT",
            x,
            y
        )
        box:SetBackdrop({
            bgFile =
                "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile =
                "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 9,
            insets = {
                left = 3,
                right = 3,
                top = 3,
                bottom = 3,
            },
        })
        box:SetBackdropColor(
            0.05,
            0.05,
            0.05,
            0.94
        )

        local titleText =
            box:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )
        titleText:SetPoint(
            "TOP",
            box,
            "TOP",
            0,
            -8
        )
        titleText:SetWidth(
            width - 16
        )
        titleText:SetJustifyH(
            "CENTER"
        )
        titleText:SetWordWrap(
            true
        )
        titleText:SetNonSpaceWrap(
            false
        )
        titleText:SetText(
            title
        )

        if subtitle
            and subtitle ~= ""
        then
            local subtitleText =
                box:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontHighlightSmall"
                )
            subtitleText:SetPoint(
                "TOP",
                titleText,
                "BOTTOM",
                0,
                -4
            )
            subtitleText:SetWidth(
                width - 18
            )
            subtitleText:SetJustifyH(
                "CENTER"
            )
            subtitleText:SetWordWrap(
                true
            )
            subtitleText:SetNonSpaceWrap(
                false
            )
            subtitleText:SetTextColor(
                0.72,
                0.72,
                0.72
            )
            subtitleText:SetText(
                subtitle
            )
        end

        return box
    end

    local function CreateVerticalConnector(
        parent,
        centerX,
        topY,
        height
    )
        local arrow =
            CreateFrame(
                "Frame",
                nil,
                parent
            )

        arrow:SetSize(
            18,
            height + 10
        )
        arrow:SetPoint(
            "TOPLEFT",
            parent,
            "TOPLEFT",
            centerX - 9,
            topY
        )

        arrow:SetFrameLevel(
            (
                parent:GetFrameLevel()
                or 0
            ) + 50
        )

        local shaft =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        shaft:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        shaft:SetWidth(2)
        shaft:SetHeight(height)
        shaft:SetPoint(
            "TOP",
            arrow,
            "TOP",
            0,
            0
        )

        local leftHead =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        leftHead:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        leftHead:SetSize(
            8,
            2
        )
        leftHead:SetPoint(
            "CENTER",
            arrow,
            "TOP",
            -3,
            -height
        )
        leftHead:SetRotation(
            math.rad(
                -45
            )
        )

        local rightHead =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        rightHead:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        rightHead:SetSize(
            8,
            2
        )
        rightHead:SetPoint(
            "CENTER",
            arrow,
            "TOP",
            3,
            -height
        )
        rightHead:SetRotation(
            math.rad(
                45
            )
        )

        return arrow
    end

    local function CreateHorizontalConnector(
        parent,
        leftX,
        centerY,
        width
    )
        local arrow =
            CreateFrame(
                "Frame",
                nil,
                parent
            )

        arrow:SetSize(
            width + 10,
            18
        )
        arrow:SetPoint(
            "TOPLEFT",
            parent,
            "TOPLEFT",
            leftX,
            centerY + 9
        )

        arrow:SetFrameLevel(
            (
                parent:GetFrameLevel()
                or 0
            ) + 50
        )

        local shaft =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        shaft:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        shaft:SetHeight(2)
        shaft:SetWidth(
            math.max(
                2,
                width - 5
            )
        )
        shaft:SetPoint(
            "LEFT",
            arrow,
            "LEFT",
            0,
            0
        )

        local upperHead =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        upperHead:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        upperHead:SetSize(
            8,
            2
        )
        upperHead:SetPoint(
            "CENTER",
            arrow,
            "LEFT",
            width,
            3
        )
        upperHead:SetRotation(
            math.rad(
                -45
            )
        )

        local lowerHead =
            arrow:CreateTexture(
                nil,
                "OVERLAY"
            )
        lowerHead:SetColorTexture(
            0.90,
            0.72,
            0.20,
            0.95
        )
        lowerHead:SetSize(
            8,
            2
        )
        lowerHead:SetPoint(
            "CENTER",
            arrow,
            "LEFT",
            width,
            -3
        )
        lowerHead:SetRotation(
            math.rad(
                45
            )
        )

        return arrow
    end

    AddHelpHeading(
        routingHelpContent,
        "1. Routing Cascade",
        routingY
    )
    routingY = routingY - 32

    local centerX = 180
    local boxW = 330
    local boxH = 52

    local cascadeBox1Y = routingY
    CreateInfoBox(
        routingHelpContent,
        centerX,
        cascadeBox1Y,
        boxW,
        boxH,
        "Item Found",
        "WBGR checks eligible tracked characters."
    )

    local cascadeBox2Y =
        cascadeBox1Y
        - boxH
        - 26

    CreateVerticalConnector(
        routingHelpContent,
        centerX + math.floor(boxW / 2),
        cascadeBox2Y + 22,
        12
    )

    CreateInfoBox(
        routingHelpContent,
        centerX,
        cascadeBox2Y,
        boxW,
        boxH,
        "Does it meet the upgrade threshold?",
        "Yes: route as a priority upgrade.  No: keep checking."
    )

    local cascadeBox3Y =
        cascadeBox2Y
        - boxH
        - 26

    CreateVerticalConnector(
        routingHelpContent,
        centerX + math.floor(boxW / 2),
        cascadeBox3Y + 22,
        12
    )

    CreateInfoBox(
        routingHelpContent,
        centerX,
        cascadeBox3Y,
        boxW,
        boxH,
        "Is it still a smaller upgrade?",
        "Yes: route as a smaller upgrade.  No: keep checking."
    )

    local cascadeBox4Y =
        cascadeBox3Y
        - boxH
        - 26

    CreateVerticalConnector(
        routingHelpContent,
        centerX + math.floor(boxW / 2),
        cascadeBox4Y + 22,
        12
    )

    CreateInfoBox(
        routingHelpContent,
        centerX,
        cascadeBox4Y,
        boxW,
        boxH,
        "Could it still be useful later?",
        "Yes: reserve it for later.  No: send it onwards or mark it not needed."
    )

    local tieBracketX =
        centerX
        + boxW
        + 16
    local tieTopCenterY =
        cascadeBox2Y
        - math.floor(boxH / 2)
    local tieBottomCenterY =
        cascadeBox4Y
        - math.floor(boxH / 2)
    local tieBracketHeight =
        math.abs(
            tieBottomCenterY
            - tieTopCenterY
        )

    local tieBracket =
        routingHelpContent:CreateTexture(
            nil,
            "ARTWORK"
        )
    tieBracket:SetColorTexture(
        0.90,
        0.72,
        0.20,
        0.95
    )
    tieBracket:SetWidth(2)
    tieBracket:SetHeight(tieBracketHeight)
    tieBracket:SetPoint(
        "TOPLEFT",
        routingHelpContent,
        "TOPLEFT",
        tieBracketX,
        tieTopCenterY
    )

    local tieTopTick =
        routingHelpContent:CreateTexture(
            nil,
            "ARTWORK"
        )
    tieTopTick:SetColorTexture(
        0.90,
        0.72,
        0.20,
        0.95
    )
    tieTopTick:SetSize(10, 2)
    tieTopTick:SetPoint(
        "RIGHT",
        tieBracket,
        "TOPLEFT",
        0,
        0
    )

    local tieBottomTick =
        routingHelpContent:CreateTexture(
            nil,
            "ARTWORK"
        )
    tieBottomTick:SetColorTexture(
        0.90,
        0.72,
        0.20,
        0.95
    )
    tieBottomTick:SetSize(10, 2)
    tieBottomTick:SetPoint(
        "RIGHT",
        tieBracket,
        "BOTTOMLEFT",
        0,
        0
    )

    local tieMidY =
        cascadeBox3Y
        - math.floor(boxH / 2)

    local tieBoxX = tieBracketX + 24
    local tieBoxW = 225
    local tieBoxH = 78
    local tieBoxY =
        tieMidY
        + math.floor(tieBoxH / 2)

    CreateHorizontalConnector(
        routingHelpContent,
        tieBracketX + 10,
        tieMidY,
        tieBoxX - (tieBracketX + 10)
    )

    CreateInfoBox(
        routingHelpContent,
        tieBoxX,
        tieBoxY,
        tieBoxW,
        tieBoxH,
        "More than one character qualifies?",
        "Roster Priority breaks the tie within the same routing tier."
    )

    routingY = cascadeBox4Y - boxH - 20

    local _, cascadeNoteHeight =
        AddHelpBody(
            routingHelpContent,
            "Routing can change after characters equip better gear, change specs, or finish initialization.",
            routingY
        )
    routingY =
        routingY
        - cascadeNoteHeight
        - 30

    AddHelpHeading(
        routingHelpContent,
        "2. Recommended Workflow",
        routingY
    )
    routingY = routingY - 34

    local workflowY = routingY
    local workflowGap = 14
    local workflowH = 78

    local step1X = 0
    local step1W = 150

    local step2X =
        step1X
        + step1W
        + workflowGap
    local step2W = 185

    local step3X =
        step2X
        + step2W
        + workflowGap
    local step3W = 245

    local step4X =
        step3X
        + step3W
        + workflowGap
    local step4W = 180

    CreateInfoBox(
        routingHelpContent,
        step1X,
        workflowY,
        step1W,
        workflowH,
        "1. To Do",
        "Handle mail and routed gear."
    )

    CreateHorizontalConnector(
        routingHelpContent,
        step1X + step1W,
        workflowY - math.floor(workflowH / 2),
        workflowGap
    )

    CreateInfoBox(
        routingHelpContent,
        step2X,
        workflowY,
        step2W,
        workflowH,
        "2. Recommendations",
        "Equip current upgrades."
    )

    CreateHorizontalConnector(
        routingHelpContent,
        step2X + step2W,
        workflowY - math.floor(workflowH / 2),
        workflowGap
    )

    CreateInfoBox(
        routingHelpContent,
        step3X,
        workflowY,
        step3W,
        workflowH,
        "3. Optional Tools",
        "Gather Gear: other usable gear.\nGear Search: locate tracked gear."
    )

    CreateHorizontalConnector(
        routingHelpContent,
        step3X + step3W,
        workflowY - math.floor(workflowH / 2),
        workflowGap
    )

    CreateInfoBox(
        routingHelpContent,
        step4X,
        workflowY,
        step4W,
        workflowH,
        "4. Review Leftovers",
        "Store, route, or clean up gear that is no longer needed."
    )

    routingY =
        routingY
        - workflowH
        - 18

    local _, workflowNoteHeight =
        AddHelpBody(
            routingHelpContent,
            "After you equip or move gear, WBGR recalculates the remaining routing cascade.",
            routingY
        )
    routingY =
        routingY
        - workflowNoteHeight
        - 30

    AddHelpHeading(
        routingHelpContent,
        "3. Weapon Setup Rules",
        routingY
    )
    routingY = routingY - 30

    local _, weaponIntroHeight =
        AddHelpBody(
            routingHelpContent,
            "WBGR recommends complete usable weapon setups.",
            routingY
        )
    routingY =
        routingY
        - weaponIntroHeight
        - 18

    local weaponRow1Y = routingY
    local weaponBoxW = 190
    local weaponBoxH = 54
    local weaponGap = 24

    -- Top row: 2H family.
    local topRowWidth =
        (
            weaponBoxW * 2
        )
        + weaponGap
    local topStartX =
        math.floor(
            (
                940
                - topRowWidth
            ) / 2
        )

    CreateInfoBox(
        routingHelpContent,
        topStartX,
        weaponRow1Y,
        weaponBoxW,
        weaponBoxH,
        "2H",
        "Complete by itself"
    )

    CreateInfoBox(
        routingHelpContent,
        topStartX
            + weaponBoxW
            + weaponGap,
        weaponRow1Y,
        weaponBoxW,
        weaponBoxH,
        "2H + 2H",
        "Complete Fury Dual 2H setup"
    )

    -- Bottom row: paired 1H family.
    local bottomRowWidth =
        (
            weaponBoxW * 3
        )
        + (
            weaponGap * 2
        )
    local bottomStartX =
        math.floor(
            (
                940
                - bottomRowWidth
            ) / 2
        )
    local bottomY =
        weaponRow1Y
        - weaponBoxH
        - 16

    CreateInfoBox(
        routingHelpContent,
        bottomStartX,
        bottomY,
        weaponBoxW,
        weaponBoxH,
        "1H + 1H",
        "Complete Dual 1H setup"
    )

    CreateInfoBox(
        routingHelpContent,
        bottomStartX
            + weaponBoxW
            + weaponGap,
        bottomY,
        weaponBoxW,
        weaponBoxH,
        "1H + Shield",
        "Complete paired setup"
    )

    CreateInfoBox(
        routingHelpContent,
        bottomStartX
            + (
                weaponBoxW
                + weaponGap
            ) * 2,
        bottomY,
        weaponBoxW,
        weaponBoxH,
        "1H + Off-hand",
        "Complete paired setup"
    )

    routingY =
        weaponRow1Y
        - (
            weaponBoxH * 2
        )
        - 38

    local _, weaponRuleHeight =
        AddHelpBody(
            routingHelpContent,
            "WBGR waits until all required pieces are available before recommending the setup.",
            routingY
        )
    routingY =
        routingY
        - weaponRuleHeight
        - 14

    local _, weaponSettingsHeight =
        AddHelpBody(
            routingHelpContent,
            "Weapon routing can also be affected by All Eligible, Saved Setup, Custom Weapons, and class-specific weapon overrides.",
            routingY
        )
    routingY =
        routingY
        - weaponSettingsHeight
        - 30

    local footer =
        routingHelpContent:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )
    footer:SetPoint(
        "TOPLEFT",
        routingHelpContent,
        "TOPLEFT",
        0,
        routingY
    )
    footer:SetPoint(
        "RIGHT",
        routingHelpContent,
        "RIGHT",
        -8,
        0
    )
    footer:SetJustifyH(
        "LEFT"
    )
    footer:SetTextColor(
        0.62,
        0.62,
        0.62
    )
    footer:SetText(
        "Need setup help? See Getting Started.  Have a question? See Help & FAQ."
    )
    routingY = routingY - 24

    routingHelpContent:SetHeight(
        math.abs(routingY)
        + 24
    )

    local gettingStartedPanel,
        gettingStartedScroll,
        gettingStartedContent =
            CreateHelpScrollPanel()

    local jumpLabel =
        gettingStartedPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )
    jumpLabel:SetPoint(
        "TOPLEFT",
        0,
        1
    )
    jumpLabel:SetText(
        "Jump to:"
    )

    local jumpDropdown =
        CreateFrame(
            "Frame",
            nil,
            gettingStartedPanel,
            "UIDropDownMenuTemplate"
        )
    jumpDropdown:SetPoint(
        "LEFT",
        jumpLabel,
        "RIGHT",
        -8,
        -1
    )
    UIDropDownMenu_SetWidth(
        jumpDropdown,
        190
    )

    gettingStartedScroll:ClearAllPoints()
    gettingStartedScroll:SetPoint(
        "TOPLEFT",
        0,
        -34
    )
    gettingStartedScroll:SetPoint(
        "BOTTOMRIGHT",
        -28,
        0
    )

    local sectionOffsets = {}
    local gettingY = 0

    local function AddGettingStartedSection(
        key,
        title,
        body,
        buttonText,
        buttonCallback
    )
        sectionOffsets[key] =
            math.abs(
                gettingY
            )

        AddHelpHeading(
            gettingStartedContent,
            title,
            gettingY
        )
        gettingY = gettingY - 28

        local _, bodyHeight =
            AddHelpBody(
                gettingStartedContent,
                body,
                gettingY
            )
        gettingY =
            gettingY
            - bodyHeight
            - 10

        if buttonText
            and buttonCallback
        then
            CreateHelpNavButton(
                gettingStartedContent,
                buttonText,
                gettingY,
                buttonCallback
            )
            gettingY =
                gettingY - 36
        else
            gettingY =
                gettingY - 12
        end

        gettingY =
            gettingY - 16
    end

    local function OpenMainTab(
        key
    )
        local frame =
            WGRMailTracker.frame

        if frame
            and frame.customWeaponsPanel
        then
            frame.customWeaponsPanel:Hide()
        end

        WGRShowMainTab(
            key
        )
    end

    local function OpenRoutingSettings()
        local frame =
            WGRMailTracker.frame

        OpenMainTab(
            "SETTINGS"
        )

        if frame
            and frame.ShowSettingsTab
        then
            frame.ShowSettingsTab(
                "ROUTING"
            )
        end
    end

    local function OpenGearFinderView(
        viewKey
    )
        local frame =
            WGRMailTracker.frame

        OpenMainTab(
            "GEAR_FINDER"
        )

        if frame
            and frame.ShowGearFinderView
        then
            frame.ShowGearFinderView(
                viewKey
            )
        end
    end

    AddGettingStartedSection(
        "OVERVIEW",
        "Getting Started",
        "WBGR works best after you review your roster and a few basic routing settings. The steps below walk through a simple first-time setup. WBGR learns characters as you log in. If you already use Altoholic/DataStore, available character information may be imported automatically. You do not need to configure every optional feature before you start using the addon.",
        nil,
        nil
    )

    AddGettingStartedSection(
        "ROSTER",
        "1. Review the Roster and Set Priority",
        "Open Roster and make sure WBGR is managing the characters you want. Active and Ignored characters stay part of tracked storage, while Removed characters are left out of normal routing (great for bank alts). Arrange the roster in the order you want characters considered when more than one character is equally eligible for an item.",
        "Open Roster",
        function()
            OpenMainTab(
                "ROSTER"
            )
        end
    )

    AddGettingStartedSection(
        "SPEC_MODE",
        "2. Choose Spec Mode",
        "Settings > Routing controls which specs WBGR considers for each character. Current Spec Only is the simplest starting point. All Specs lets every class spec participate. Custom lets you choose specific specs for individual characters from the Roster. You can also let lower-level characters collect gear for all class specs if you are not sure yet which spec you want to play.",
        "Open Routing Settings",
        OpenRoutingSettings
    )

    AddGettingStartedSection(
        "WEAPONS",
        "3. Configure Weapons",
        "Choose how broadly WBGR should route weapons in Settings > Routing. All Eligible is the most flexible option. Saved Setup limits routing to the weapons your character is currently using, even if other weapons are eligible. For example, if your Mage is using a 2H weapon, WBGR will route 2H weapons to that character but not 1H weapons or off-hands. Per-character Custom Weapons are set from the Roster and can override the global weapon preferences when needed. Settings > Routing also includes special weapon overrides for cases such as Rogue Agility Daggers, Demon Hunter Warglaives, and Fury Dual 2H preferences.",
        "Open Routing Settings",
        OpenRoutingSettings
    )

    AddGettingStartedSection(
        "THRESHOLD",
        "4. Set the Upgrade Threshold",
        "The upgrade threshold controls what WBGR considers a high-priority upgrade. For example, with a threshold of +10, an item that is at least 10 item levels better than the character's current gear qualifies for the highest upgrade tier. Smaller upgrades are not ignored. If no character qualifies for the threshold tier, WBGR can still route an item as a smaller positive upgrade. If an item is not an upgrade right now but may still be useful later, WBGR can reserve it for a character who may need it. Set the default threshold in Settings > Routing. Individual characters can also use a custom threshold set from the Roster.",
        "Open Routing Settings",
        OpenRoutingSettings
    )

    AddGettingStartedSection(
        "TODO",
        "5. Work the To Do List",
        "To Do shows actions that need your attention, such as retrieving mail or moving routed gear out of Bags or Personal Bank. Under Urgency sorting, the character you are currently playing is pinned to the top so you can quickly see what you can handle right now.",
        "Open To Do",
        function()
            OpenMainTab(
                "MAIL"
            )
        end
    )

    AddGettingStartedSection(
        "WORKFLOW",
        "6. Follow the Recommended Workflow",
        "A simple way to use WBGR is: first, check To Do and handle any mail or routed gear that needs attention. Next, use Recommendations to equip the upgrades WBGR has identified for the current character. Check Gather Gear if you want to look for additional usable gear stored elsewhere in the warband, and use Gear Search whenever you need to find where tracked gear is currently stored. After you equip or move gear, WBGR recalculates what should happen to the remaining items. Because routing can change as higher-priority characters improve, it usually makes sense to work through your roster from higher priority to lower priority. When you are ready to clear out older gear, use Storage Cleanup to review items your alts no longer need.",
        nil,
        nil
    )

    AddGettingStartedSection(
        "GEAR_FINDER",
        "6. Use Gear Finder Recommendations",
        "Recommendations is the normal place to start when you are ready to equip an alt. WBGR shows the strongest currently available upgrades first. It also makes sure weapon recommendations are actually usable. If your spec needs two pieces, such as a one-handed weapon plus an off-hand or shield, WBGR waits until the full setup is available before recommending it. Check To Do first, then use Recommendations to work through the upgrades WBGR has identified.",
        "Open Recommendations",
        function()
            OpenGearFinderView(
                "RECOMMENDATIONS"
            )
        end
    )

    AddGettingStartedSection(
        "GATHER",
        "7. Check Gather Gear When Needed",
        "Gather Gear is a helpful follow-up when you want to look for other usable gear stored elsewhere in the warband. It is especially useful after changing specs, weapon needs, or roster priority. The results show gear the current character may be able to use. However, they do not mean every item shown is definitely an upgrade.",
        "Open Gather Gear",
        function()
            OpenGearFinderView(
                "GATHER"
            )
        end
    )

    AddGettingStartedSection(
        "GEAR_SEARCH",
        "8. Locate Gear with Gear Search",
        "Gear Search is the warband-wide storage locator. Use it when you want to find where tracked gear is currently stored across Bags, Personal Bank, Warband Bank, or Mail. Gear Search tells you where an item currently is regardless of who it is being routed to.",
        "Open Gear Search",
        function()
            OpenGearFinderView(
                "SEARCH"
            )
        end
    )

    AddGettingStartedSection(
        "STORAGE_CLEANUP",
        "9. Storage Cleanup (BETA)",
        "Storage Cleanup helps you review gear and decide if it's still needed. Items marked for CLEAN UP are not needed for alts and can be disposed of (AH, disenchant, sell, etc).",
        "Open Storage Cleanup",
        function()
            OpenGearFinderView(
                "CLEANUP"
            )
        end
    )

    gettingStartedContent:SetHeight(
        math.abs(gettingY)
        + 24
    )

    local jumpSections = {
        {"OVERVIEW", "Overview"},
        {"ROSTER", "Roster & Priority"},
        {"SPEC_MODE", "Spec Mode"},
        {"WEAPONS", "Weapons"},
        {"THRESHOLD", "Upgrade Threshold"},
        {"TODO", "To Do & Mail"},
        {"WORKFLOW", "Recommended Workflow"},
        {"GEAR_FINDER", "Gear Finder"},
        {"GATHER", "Gather Gear"},
        {"GEAR_SEARCH", "Gear Search"},
        {"STORAGE_CLEANUP", "Storage Cleanup (BETA)"},
    }

    UIDropDownMenu_SetText(
        jumpDropdown,
        "Overview"
    )

    UIDropDownMenu_Initialize(
        jumpDropdown,
        function()
            for _, entry
                in ipairs(
                    jumpSections
                )
            do
                local info =
                    UIDropDownMenu_CreateInfo()

                info.text =
                    entry[2]

                info.func =
                    function()
                        UIDropDownMenu_SetText(
                            jumpDropdown,
                            entry[2]
                        )

                        gettingStartedScroll:SetVerticalScroll(
                            sectionOffsets[entry[1]]
                            or 0
                        )
                    end

                UIDropDownMenu_AddButton(
                    info
                )
            end
        end
    )


    local faqPanel,
        faqScroll,
        faqContent =
            CreateHelpScrollPanel()

    local faqY = 0

    AddHelpHeading(
        faqContent,
        "Help & FAQ",
        faqY
    )
    faqY = faqY - 34

    local _, faqIntroHeight =
        AddHelpBody(
            faqContent,
            "Common questions about routing, storage, recommendations, and troubleshooting.",
            faqY
        )
    faqY =
        faqY
        - faqIntroHeight
        - 24

    local faqEntries = {
        {
            "1. What does WBGR actually do?",
            "WBGR helps identify and route useful Warbound and Bind-on-Equip gear among the characters in your roster. It is especially useful for gearing alts and newly leveled characters. WBGR evaluates which characters can use an item, who benefits from it most, and where the item should go next."
        },
        {
            "2. What do the different colors and statuses mean?",
            "Upgrade (Gold) means the item is a strong current upgrade WBGR recommends. Potential Upgrade (Magenta) means the item may still be useful, but it is not the primary recommendation right now. Reserved (Blue) means the item is not an upgrade right now but may still be useful to a character later. Send Onwards (Red) means the current character should not keep the item and WBGR has another destination for it. Not Needed (Gray) means the item is not currently useful for routing or upgrading. CHECK means WBGR needs more information before it can make a final routing decision. Logging into the affected character may allow WBGR to update the missing information and reevaluate the item."
        },
        {
            "3. What do BAG, PBK, WBK, and MAIL mean?",
            "BAG = Character Bags. PBK = Personal Bank. WBK = Warband Bank. MAIL = Mailbox. Gear Search shows where WBGR currently believes tracked gear is physically located."
        },
        {
            "4. How does WBGR decide who gets an item first?",
            "WBGR first looks for characters who would get a large enough upgrade to meet your configured upgrade threshold. If nobody qualifies, it can still route the item as a smaller positive upgrade. If the item is not an upgrade right now but may still be useful later, WBGR can reserve it. When more than one character qualifies at the same level, your Roster Priority decides who gets it first."
        },
        {
            "5. Why did an item change who it is being routed to?",
            "Routing is dynamic and is recalculated as characters equip gear, change specs, or otherwise change what they need. An item may move to a different character after those changes, and leftovers can sometimes return to a higher-priority character after a stronger upgrade goes elsewhere. This is normal and is one reason it usually makes sense to work through higher-priority characters first."
        },
        {
            "6. What does the upgrade threshold do?",
            "The threshold determines what WBGR treats as a high-priority upgrade. For example, with a threshold of +10, an item at least 10 item levels better qualifies for the highest upgrade tier. Smaller upgrades are still useful. If nobody qualifies for the threshold tier, WBGR can still route an item as a smaller positive upgrade. The default threshold is in Settings > Routing, and individual characters can have custom thresholds from the Roster."
        },
        {
            "7. Which Gear Finder tab should I use?",
            "Recommendations answers: What should I equip? Gather Gear answers: What other usable gear could this character gather from elsewhere? Not every Gather Gear result is necessarily an upgrade. Gear Search answers: Where is tracked gear currently stored? Storage Cleanup (BETA) helps identify gear your alts no longer need so you can review it for cleanup or disposal."
        },
        {
            "8. Why is Gear Finder not recommending an item that looks better?",
            "Several things can affect a recommendation. The item may not meet the current upgrade threshold, another item may already be the stronger recommendation, the current Spec Mode may exclude the spec that could use it, weapon eligibility or your preferred weapon setup may exclude it, a paired weapon setup may not yet be complete, or another character may currently have a stronger routing claim. Check Gather Gear if you want to see other gear the current character may be able to use."
        },
        {
            "9. Why is an item in Gather Gear but not in Recommendations?",
            "Recommendations shows upgrades WBGR currently recommends equipping. Gather Gear shows gear the current character may be able to use. Gather Gear is a compatibility locator, so not every result is necessarily an upgrade."
        },
        {
            "10. Why does Saved Setup stop some weapons from being routed to my character?",
            "Saved Setup limits weapon routing to the type of setup that character is using. For example, if a Mage is using a 2H weapon, Saved Setup can restrict that Mage to 2H weapons instead of also routing eligible 1H weapons and off-hands. If you want broader weapon routing, use All Eligible or configure Custom Weapons from the Roster."
        },
        {
            "11. Why won't Gear Finder recommend just one half of a weapon setup?",
            "Some specs need a complete setup to actually use the upgrade. Examples include 1H + Off-hand, 1H + Shield, Dual 1H, and Fury Dual 2H. WBGR waits until the required pieces are available before treating the setup as a complete recommendation."
        },
        {
            "12. How does trinket routing work?",
            "WBGR checks whether the new trinket would improve any of the character's selected specs. It compares it with the best trinkets that character already has and makes sure the new combination is actually usable. That includes checking spec restrictions and Unique-Equipped rules, so WBGR won't recommend a trinket that can't be equipped together with what the character already owns."
        },
        {
            "13. What does WBGR look at when evaluating gear?",
            "WBGR mainly looks at item level, whether a character can equip the item, primary-stat compatibility, selected specs, weapon setup preferences, and role-appropriate trinkets. When similar items have the same item level, a gold star in Recommendations marks an item with an extra useful bonus compared with the similar choices shown beside it. The default bonus preference order is Socket > Leech > Speed > Avoidance > Indestructible. WBGR does not use stat weights, simulations, or secondary-stat optimization."
        },
        {
            "14. What is the difference between Ignored and Removed characters?",
            "Ignored characters do not receive routed upgrades, but WBGR can still track eligible gear stored on them. This is useful for storage alts or other characters you do not want receiving upgrades. Removed characters are excluded from normal routing and are useful for characters such as bank alts that you no longer want participating in WBGR. Removed characters can be restored later if needed."
        },
        {
            "15. What do Ignore, KEEP, and DISPOSE do?",
            "Ignore removes a specific item from WBGR's routing and recommendation logic. KEEP protects a specific copy during Storage Cleanup even if WBGR would otherwise consider it excess. DISPOSE marks a specific copy as no longer needed so it can follow your configured disposal workflow. You can manage these choices from Gear Finder and Storage Cleanup, and ignored items can also be reviewed under Settings > Eligible Gear."
        },
        {
            "16. Why do some character names show a realm?",
            "WBGR only shows a realm label when it is needed to identify a character on another realm. Characters on your current realm are shown without a realm label."
        },
        {
            "17. Why is mail showing in Gear Search or To Do?",
            "WBGR tracks qualifying gear while it is in the mail. If tracked gear is mailed to a tracked character, Gear Search can show it as MAIL and To Do can remind you to retrieve it. Once the item is collected, returned, or otherwise leaves tracked mail, WBGR updates the location when it can confirm the change."
        },
        {
            "18. Why do some off-realm items go through the Warband Bank instead of Mail?",
            "Warbound gear can be mailed to characters on another realm. Regular Bind-on-Equip (BoE) gear cannot be mailed cross-realm, so WBGR routes those items through the Warband Bank instead."
        },
        {
            "19. Why does a Personal Bank To Do entry remain even when my bank is closed?",
            "WBGR cannot see the current contents of a closed Personal Bank. It keeps the last known PBK information until the Personal Bank is opened again and can be checked. This prevents valid reminders from disappearing just because you logged in or reloaded."
        },
        {
            "20. Why are Warbound and Bind-on-Equip DISPOSE items shown separately?",
            "Warbound and Bind-on-Equip gear can have different disposal options and destinations. WBGR keeps them separate so each type can follow the disposal method you configured for it."
        },
        {
            "21. How are storage location and routing destination different?",
            "Gear Search tells you where WBGR currently believes an item is stored. Routing is separate: it decides where that item should go next. An item can stay in the same physical location while its routing destination changes."
        },
        {
            "22. What should I do if WBGR seems out of date?",
            "Open or rescan the relevant storage location if available. WBGR updates automatically as it observes Bags, Personal Bank, Warband Bank, Mail, and equipped gear, but some locations cannot be verified while they are closed or inaccessible."
        },
        {
            "23. Do I need Altoholic or DataStore to use WBGR?",
            "No. WBGR tracks its own character information. If Altoholic/DataStore are already installed, WBGR can use available character information to help populate its roster."
        },
    }

    for _, entry in ipairs(faqEntries) do
        AddHelpHeading(
            faqContent,
            entry[1],
            faqY
        )
        faqY = faqY - 27

        local _, bodyHeight =
            AddHelpBody(
                faqContent,
                entry[2],
                faqY
            )
        faqY =
            faqY
            - bodyHeight
            - 24
    end

    faqContent:SetHeight(
        math.abs(faqY)
        + 24
    )

    local function ShowAboutSubtab(
        key,
        skipRemember
    )
        if not skipRemember
            and WarboundGearRouterDB
            and WarboundGearRouterDB.interface
        then
            WarboundGearRouterDB.interface.lastAboutTab =
                key
        end

        commandsPanel:SetShown(
            key == "COMMANDS"
        )
        gearPanel:SetShown(
            key == "GEAR"
        )
        routingHelpPanel:SetShown(
            key == "ROUTING_HELP"
        )
        gettingStartedPanel:SetShown(
            key == "GETTING_STARTED"
        )
        faqPanel:SetShown(
            key == "FAQ"
        )
        whatsNewPanel:SetShown(
            key == "WHATS_NEW"
        )

        for tabKey, button
            in pairs(
                aboutTabs
            )
        do
            local selected =
                tabKey == key

            button.selected =
                selected

            if selected then
                button.label:SetTextColor(
                    1.00,
                    0.82,
                    0.00
                )
                button:SetBackdropColor(
                    0.10,
                    0.10,
                    0.10,
                    0.98
                )
            else
                button.label:SetTextColor(
                    1.00,
                    1.00,
                    1.00
                )
                button:SetBackdropColor(
                    0.04,
                    0.04,
                    0.04,
                    0.92
                )
            end
        end
    end

    commandsTab:SetScript(
        "OnClick",
        function()
            ShowAboutSubtab(
                "COMMANDS"
            )
        end
    )

    gearTab:SetScript(
        "OnClick",
        function()
            ShowAboutSubtab(
                "GEAR"
            )
        end
    )

    routingHelpTab:SetScript(
        "OnClick",
        function()
            ShowAboutSubtab(
                "ROUTING_HELP"
            )
        end
    )

    gettingStartedTab:SetScript(
        "OnClick",
        function()
            ShowAboutSubtab(
                "GETTING_STARTED"
            )
        end
    )

    faqTab:SetScript(
        "OnClick",
        function()
            ShowAboutSubtab(
                "FAQ"
            )
        end
    )

    aboutPage.ShowSubtab =
        ShowAboutSubtab

    ShowAboutSubtab(
        "GETTING_STARTED",
        true
    )
end


local function WGRMailCreateTrackerFrame()
    if WGRMailTracker.frame then
        return
            WGRMailTracker.frame
    end

    local frame =
        CreateFrame(
            "Frame",
            "WGRCheckMailFrame",
            UIParent,
            "BackdropTemplate"
        )

    -- Register immediately so repeated minimap clicks can never
    -- stack duplicate main-window backdrops.
    WGRMailTracker.frame =
        frame

    InitializeDatabase()

    local savedPosition =
        WarboundGearRouterDB.mainWindow

    local minimumWindowHeight = 470
    local maximumWindowHeight = math.max(
        minimumWindowHeight,
        math.floor((UIParent:GetHeight() or 900) - 40)
    )
    local savedHeight = tonumber(savedPosition.height) or minimumWindowHeight
    savedHeight = math.max(
        minimumWindowHeight,
        math.min(maximumWindowHeight, savedHeight)
    )

    frame:SetSize(
        950,
        savedHeight
    )

    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(
            950,
            minimumWindowHeight,
            950,
            maximumWindowHeight
        )
    else
        frame:SetMinResize(950, minimumWindowHeight)
        frame:SetMaxResize(950, maximumWindowHeight)
    end

    frame:SetPoint(
        savedPosition.point
            or "CENTER",
        UIParent,
        savedPosition.relativePoint
            or "CENTER",
        savedPosition.x
            or 360,
        savedPosition.y
            or 100
    )

    frame:SetFrameStrata(
        "DIALOG"
    )

    -- Keep WBGR on its existing high DIALOG strata, but let the main
    -- window and Mail Router naturally trade front-most order when the
    -- user interacts with either one. SetToplevel is applied only to
    -- these two WBGR root windows; no addon-wide/global focus manager.
    frame:SetToplevel(
        true
    )

    frame:SetMovable(
        true
    )

    frame:EnableMouse(
        true
    )

    frame:SetClampedToScreen(
        true
    )

    frame:SetBackdrop(
        {
            bgFile =
                "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile =
                "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 16,
            insets = {
                left = 4,
                right = 4,
                top = 4,
                bottom = 4,
            },
        }
    )

    local solidBackground =
        frame:CreateTexture(
            nil,
            "BACKGROUND",
            nil,
            -8
        )

    solidBackground:SetPoint(
        "TOPLEFT",
        frame,
        "TOPLEFT",
        4,
        -4
    )

    solidBackground:SetPoint(
        "BOTTOMRIGHT",
        frame,
        "BOTTOMRIGHT",
        -4,
        4
    )

    solidBackground:SetColorTexture(
        0.02,
        0.02,
        0.02,
        1
    )

    frame.WGRSolidBackground =
        solidBackground

    function frame:WGRApplyBackgroundOpacity()
        local percent =
            WarboundGearRouterDB.interface.backgroundOpacity
            or 50

        percent =
            math.max(
                0,
                math.min(
                    100,
                    percent
                )
            )

        if percent <= 50 then
            local legacyScale =
                percent / 50

            self:SetBackdropColor(
                0.05,
                0.05,
                0.05,
                0.96 * legacyScale
            )

            if self.WGRSolidBackground then
                self.WGRSolidBackground:SetAlpha(
                    0
                )
            end
        else
            self:SetBackdropColor(
                0.05,
                0.05,
                0.05,
                0.96
            )

            local solidAlpha =
                (percent - 50)
                / 50

            if self.WGRSolidBackground then
                self.WGRSolidBackground:SetAlpha(
                    solidAlpha
                )
            end
        end
    end

    frame:WGRApplyBackgroundOpacity()

    local close =
        CreateFrame(
            "Button",
            nil,
            frame,
            "UIPanelCloseButton"
        )

    close:SetPoint(
        "TOPRIGHT",
        frame,
        "TOPRIGHT",
        -3,
        -3
    )

    local title =
        frame:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    title:SetPoint(
        "TOP",
        frame,
        "TOP",
        0,
        -12
    )

    title:SetText(
        "Warbound Gear Router"
    )

    local routingPauseButton =
        CreateFrame(
            "Button",
            nil,
            frame,
            "UIPanelButtonTemplate"
        )

    routingPauseButton:SetSize(
        150,
        22
    )

    routingPauseButton:SetPoint(
        "TOP",
        frame,
        "TOP",
        0,
        -34
    )

    -- Draw the state text on a child frame above the button template.
    -- The red button artwork can otherwise cover font regions created
    -- directly on the template.
    local routingPauseLabelFrame =
        CreateFrame(
            "Frame",
            nil,
            routingPauseButton
        )

    routingPauseLabelFrame:SetAllPoints(
        routingPauseButton
    )

    routingPauseLabelFrame:SetFrameLevel(
        routingPauseButton:GetFrameLevel()
        + 10
    )

    routingPauseLabelFrame:EnableMouse(
        false
    )

    local routingPauseLabel =
        routingPauseLabelFrame:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    routingPauseLabel:SetPoint(
        "CENTER",
        routingPauseLabelFrame,
        "CENTER",
        0,
        0
    )

    routingPauseLabel:SetJustifyH(
        "CENTER"
    )

    routingPauseLabel:SetJustifyV(
        "MIDDLE"
    )

    routingPauseLabel:SetText(
        WGRRoutingIsPaused()
        and "WBGR: PAUSED"
        or "WBGR: ACTIVE"
    )

    routingPauseLabel:SetTextColor(
        WGRRoutingIsPaused()
        and 1.00
        or 0.30,
        WGRRoutingIsPaused()
        and 0.30
        or 1.00,
        0.20
    )

    routingPauseButton.WGRRoutingLabel =
        routingPauseLabel

    routingPauseButton.WGRRoutingLabelFrame =
        routingPauseLabelFrame

    routingPauseButton:SetScript(
        "OnClick",
        function(self)
            WGRSetRoutingPaused(
                not WGRRoutingIsPaused()
            )

            WGRUpdateRoutingPauseButton(
                self
            )
        end
    )

    routingPauseButton:SetScript(
        "OnEnter",
        function(self)
            GameTooltip:SetOwner(
                self,
                "ANCHOR_RIGHT"
            )
            GameTooltip:SetText(
                "Master WBGR Toggle"
            )
            GameTooltip:AddLine(
                "Pause live tooltips, overlays, Gear Finder, and BAG-only routing. Storage/mail/spec tracking stays active.",
                1.00,
                1.00,
                1.00,
                true
            )
            GameTooltip:Show()
        end
    )

    routingPauseButton:SetScript(
        "OnLeave",
        function()
            GameTooltip:Hide()
        end
    )

    frame.routingPauseButton =
        routingPauseButton

    WGRRoutingPauseButton =
        routingPauseButton

    WGRUpdateRoutingPauseButton(
        routingPauseButton
    )

    -- Draggable title/header area.
    local dragHandle =
        CreateFrame(
            "Frame",
            nil,
            frame
        )

    dragHandle:SetPoint(
        "TOPLEFT",
        frame,
        "TOPLEFT",
        8,
        -4
    )

    dragHandle:SetPoint(
        "TOPRIGHT",
        frame,
        "TOPRIGHT",
        -36,
        -4
    )

    dragHandle:SetHeight(
        38
    )

    dragHandle:EnableMouse(
        true
    )

    dragHandle:RegisterForDrag(
        "LeftButton"
    )

    dragHandle:SetScript(
        "OnDragStart",
        function()
            frame:StartMoving()
        end
    )

    dragHandle:SetScript(
        "OnDragStop",
        function()
            frame:StopMovingOrSizing()

            local point,
                  relativeTo,
                  relativePoint,
                  xOfs,
                  yOfs =
                frame:GetPoint(
                    1
                )

            -- Update only the position fields so user-selected window
            -- height and any future window preferences are preserved.
            WarboundGearRouterDB.mainWindow.point =
                point or "CENTER"
            WarboundGearRouterDB.mainWindow.relativePoint =
                relativePoint or "CENTER"
            WarboundGearRouterDB.mainWindow.x =
                xOfs or 0
            WarboundGearRouterDB.mainWindow.y =
                yOfs or 0
            WarboundGearRouterDB.mainWindow.height =
                frame:GetHeight() or minimumWindowHeight
        end
    )

    -- Vertical resize grip.  The window can grow downward/upward from its
    -- original 470px height, but cannot be made smaller than the established
    -- layout.  Width remains fixed so approved page layouts do not shift.
    local resizeGrip =
        CreateFrame(
            "Button",
            nil,
            frame
        )

    resizeGrip:SetSize(
        22,
        22
    )
    resizeGrip:SetPoint(
        "BOTTOMRIGHT",
        frame,
        "BOTTOMRIGHT",
        -5,
        5
    )
    resizeGrip:SetFrameLevel(
        frame:GetFrameLevel() + 20
    )

    -- Draw a compact corner-connected resize grip.  Each diagonal spans
    -- between the bottom and right edges so the control reads as part of the
    -- window frame instead of as three floating slash marks.
    local gripLines = {}
    local gripInsets = { 5, 9, 13 }

    for index, inset in ipairs(gripInsets) do
        local line = resizeGrip:CreateTexture(nil, "OVERLAY")
        line:SetTexture("Interface\\Buttons\\WHITE8X8")
        line:SetSize(inset * 1.4142, 1.0)
        line:SetRotation(math.rad(45))
        line:SetPoint(
            "CENTER",
            resizeGrip,
            "BOTTOMRIGHT",
            -(inset / 2),
            inset / 2
        )
        line:SetVertexColor(
            0.48,
            0.45,
            0.36,
            0.85
        )
        gripLines[index] = line
    end

    local function SetResizeGripHighlight(highlighted)
        local r, g, b, a

        if highlighted then
            r, g, b, a = 0.82, 0.68, 0.24, 1.00
        else
            r, g, b, a = 0.48, 0.45, 0.36, 0.85
        end

        for _, line in ipairs(gripLines) do
            line:SetVertexColor(r, g, b, a)
        end
    end

    resizeGrip:SetScript(
        "OnEnter",
        function(self)
            SetResizeGripHighlight(true)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("Resize WBGR")
            GameTooltip:AddLine(
                "Drag to make the window taller or return it to its original height.",
                1.00,
                1.00,
                1.00,
                true
            )
            GameTooltip:Show()
        end
    )
    resizeGrip:SetScript(
        "OnLeave",
        function()
            SetResizeGripHighlight(false)
            GameTooltip:Hide()
        end
    )

    resizeGrip:SetScript(
        "OnMouseDown",
        function(_, button)
            if button ~= "LeftButton" then
                return
            end

            frame:StartSizing("BOTTOM")
        end
    )

    resizeGrip:SetScript(
        "OnMouseUp",
        function()
            frame:StopMovingOrSizing()

            -- Defensive clamp for clients where SetResizeBounds is unavailable
            -- or behaves differently under UI scaling.
            local height = math.max(
                minimumWindowHeight,
                math.min(
                    maximumWindowHeight,
                    frame:GetHeight() or minimumWindowHeight
                )
            )
            frame:SetHeight(height)
            WarboundGearRouterDB.mainWindow.height = height
        end
    )

    frame.resizeGrip = resizeGrip

    local function CreateWGRDropdown(parent, width, height)
        local button =
            CreateFrame(
                "Button",
                nil,
                parent,
                "BackdropTemplate"
            )

        button:SetSize(width, height or 22)

        button:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 10,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })

        button:SetBackdropColor(0.08, 0.08, 0.08, 0.95)

        local text =
            button:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        text:SetPoint("LEFT", button, "LEFT", 8, 0)
        text:SetPoint("RIGHT", button, "RIGHT", -25, 0)
        text:SetJustifyH("LEFT")

        local arrow =
            button:CreateTexture(
                nil,
                "ARTWORK"
            )

        arrow:SetSize(16, 16)
        arrow:SetPoint("RIGHT", button, "RIGHT", -5, 0)
        arrow:SetTexture(
            "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up"
        )

        button.valueText = text
        button.arrow = arrow

        button.SetValueText =
            function(self, value)
                self.valueText:SetText(value or "")
            end

        return button
    end

    -- Self-contained WGR navigation tabs.
    -- Avoid load-on-demand Blizzard CharacterFrame templates.
    local function CreateWGRTab(
        label,
        width
    )
        local tab =
            CreateFrame(
                "Button",
                nil,
                frame,
                "BackdropTemplate"
            )

        tab:SetSize(
            width,
            28
        )

        tab:SetBackdrop(
            {
                bgFile =
                    "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile =
                    "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true,
                tileSize = 16,
                edgeSize = 10,
                insets = {
                    left = 3,
                    right = 3,
                    top = 3,
                    bottom = 3,
                },
            }
        )

        tab:SetBackdropColor(
            0.04,
            0.04,
            0.04,
            0.92
        )

        local text =
            tab:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )

        text:SetPoint(
            "CENTER",
            tab,
            "CENTER",
            0,
            0
        )

        text:SetText(
            label
        )

        tab.label =
            text

        tab:SetScript(
            "OnEnter",
            function(self)
                if self:IsEnabled() then
                    self:SetBackdropColor(
                        0.12,
                        0.12,
                        0.12,
                        0.96
                    )
                end
            end
        )

        tab:SetScript(
            "OnLeave",
            function(self)
                if self:IsEnabled() then
                    self:SetBackdropColor(
                        0.04,
                        0.04,
                        0.04,
                        0.92
                    )
                end
            end
        )

        return tab
    end

    -- Five equal-width main tabs centered across the window.
    local tabWidth =
        160

    local tabGap =
        16

    local tabTotalWidth =
        (tabWidth * 5)
        + (tabGap * 4)

    local tabStartX =
        math.floor(
            (
                frame:GetWidth()
                - tabTotalWidth
            )
            / 2
        )

    local tabMail =
        CreateWGRTab(
            "To Do (0)",
            tabWidth
        )

    tabMail:SetPoint(
        "TOPLEFT",
        frame,
        "TOPLEFT",
        tabStartX,
        -62
    )

    local tabGearFinder =
        CreateWGRTab(
            "Gear Finder",
            tabWidth
        )

    tabGearFinder:SetPoint(
        "LEFT",
        tabMail,
        "RIGHT",
        tabGap,
        0
    )

    local tabRoster =
        CreateWGRTab(
            "Roster",
            tabWidth
        )

    tabRoster:SetPoint(
        "LEFT",
        tabGearFinder,
        "RIGHT",
        tabGap,
        0
    )

    local tabSettings =
        CreateWGRTab(
            "Settings",
            tabWidth
        )

    tabSettings:SetPoint(
        "LEFT",
        tabRoster,
        "RIGHT",
        tabGap,
        0
    )

    local tabAbout =
        CreateWGRTab(
            "About",
            tabWidth
        )

    tabAbout:SetPoint(
        "LEFT",
        tabSettings,
        "RIGHT",
        tabGap,
        0
    )

    frame.tabs = {
        MAIL =
            tabMail,
        GEAR_FINDER =
            tabGearFinder,
        ROSTER =
            tabRoster,
        SETTINGS =
            tabSettings,
        ABOUT =
            tabAbout,
    }

    -- Content starts well below tabs.
    local pageTop =
        -92

    WGRCreateGearFinderPage(
        frame,
        pageTop
    )

    -- ========================================================
    -- TO DO / RECENT ACTIVITY PAGE
    -- ========================================================
    local mailPage =
        CreateFrame(
            "Frame",
            nil,
            frame
        )

    mailPage:SetPoint(
        "TOPLEFT",
        frame,
        "TOPLEFT",
        18,
        pageTop
    )

    mailPage:SetPoint(
        "BOTTOMRIGHT",
        frame,
        "BOTTOMRIGHT",
        -18,
        18
    )

    frame.mailPage =
        mailPage

    local todoWidth =
        520

    local dividerX =
        540

    local todoTitle =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    todoTitle:SetPoint(
        "TOPLEFT",
        mailPage,
        "TOPLEFT",
        0,
        0
    )

    todoTitle:SetText(
        "To Do"
    )

    local todoSummary =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    todoSummary:SetPoint(
        "TOPLEFT",
        todoTitle,
        "BOTTOMLEFT",
        0,
        -5
    )

    todoSummary:Hide()

    todoSummary:SetWidth(
        340
    )

    todoSummary:SetJustifyH(
        "LEFT"
    )

    todoSummary:SetTextColor(
        0.72,
        0.72,
        0.72
    )

    local todoSortLabel =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    todoSortLabel:SetPoint(
        "TOPLEFT",
        todoTitle,
        "BOTTOMLEFT",
        0,
        -8
    )

    todoSortLabel:SetText(
        "Sort:"
    )

    local todoSortDropdown =
        CreateFrame(
            "Frame",
            nil,
            mailPage,
            "UIDropDownMenuTemplate"
        )

    todoSortDropdown:SetPoint(
        "LEFT",
        todoSortLabel,
        "RIGHT",
        -8,
        -1
    )

    UIDropDownMenu_SetWidth(
        todoSortDropdown,
        88
    )

    local todoSortLabels = {
        URGENCY = "Urgency",
        PRIORITY = "Priority",
        NAME = "Name",
    }

    local function WGRRefreshTodoSortDropdown()
        local mode =
            WarboundGearRouterDB.todoSortMode
            or "URGENCY"

        UIDropDownMenu_SetText(
            todoSortDropdown,
            todoSortLabels[mode]
            or "Urgency"
        )
    end

    UIDropDownMenu_Initialize(
        todoSortDropdown,
        function()
            for _, mode
                in ipairs({
                    "URGENCY",
                    "PRIORITY",
                    "NAME",
                })
            do
                local info =
                    UIDropDownMenu_CreateInfo()

                info.text =
                    todoSortLabels[mode]

                info.checked =
                    WarboundGearRouterDB.todoSortMode
                    == mode

                info.func =
                    function()
                        WarboundGearRouterDB.todoSortMode =
                            mode

                        WGRRefreshTodoSortDropdown()

                        if frame.UpdateTodoPage then
                            frame.UpdateTodoPage()
                        end
                    end

                UIDropDownMenu_AddButton(
                    info
                )
            end
        end
    )

    WGRRefreshTodoSortDropdown()

    local openRouter =
        CreateFrame(
            "Button",
            nil,
            mailPage,
            "UIPanelButtonTemplate"
        )

    openRouter:SetSize(
        124,
        23
    )

    openRouter:SetPoint(
        "TOPRIGHT",
        mailPage,
        "TOPLEFT",
        todoWidth,
        -2
    )

    openRouter:SetText(
        "Open Mail Router"
    )

    openRouter:SetScript(
        "OnClick",
        function()
            if WGRMailOpenRouterManual then
                WGRMailOpenRouterManual()
            end
        end
    )

    openRouter:SetScript(
        "OnEnter",
        function(self)
            GameTooltip:SetOwner(
                self,
                "ANCHOR_RIGHT"
            )

            GameTooltip:AddLine(
                "Open Mail Router",
                1.00,
                0.82,
                0.00
            )

            if WGRMail
                and WGRMail.mailboxOpen
            then
                GameTooltip:AddLine(
                    "Reopen the WBGR Mail Router for this character.",
                    1.00,
                    1.00,
                    1.00
                )
            else
                GameTooltip:AddLine(
                    "Open a mailbox to use the Mail Router.",
                    0.85,
                    0.85,
                    0.85
                )
            end

            GameTooltip:Show()
        end
    )

    openRouter:SetScript(
        "OnLeave",
        function()
            GameTooltip:Hide()
        end
    )

    frame.openRouterButton =
        openRouter

    local routerRequirement =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    routerRequirement:SetPoint(
        "TOPRIGHT",
        openRouter,
        "BOTTOMRIGHT",
        0,
        -3
    )

    routerRequirement:SetTextColor(
        0.62,
        0.62,
        0.62
    )

    routerRequirement:SetText(
        "Open a mailbox to use the Mail Router."
    )

    frame.routerRequirement =
        routerRequirement

    local divider =
        mailPage:CreateTexture(
            nil,
            "ARTWORK"
        )

    divider:SetColorTexture(
        1.00,
        1.00,
        1.00,
        0.28
    )

    divider:SetWidth(
        1
    )

    divider:SetPoint(
        "TOPLEFT",
        mailPage,
        "TOPLEFT",
        dividerX,
        -2
    )

    divider:SetPoint(
        "BOTTOMLEFT",
        mailPage,
        "BOTTOMLEFT",
        dividerX,
        0
    )

    local activityTitle =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    activityTitle:SetPoint(
        "TOPLEFT",
        mailPage,
        "TOPLEFT",
        dividerX + 18,
        0
    )

    activityTitle:SetText(
        "Recent Activity"
    )

    local activitySummary =
        mailPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    activitySummary:SetPoint(
        "TOPLEFT",
        activityTitle,
        "BOTTOMLEFT",
        0,
        -5
    )

    activitySummary:SetTextColor(
        0.58,
        0.58,
        0.58
    )

    activitySummary:SetText(
        ""
    )

    local todoScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            mailPage,
            "UIPanelScrollFrameTemplate"
        )

    todoScroll:SetPoint(
        "TOPLEFT",
        todoSortLabel,
        "BOTTOMLEFT",
        0,
        -14
    )

    todoScroll:SetPoint(
        "BOTTOMRIGHT",
        mailPage,
        "BOTTOMLEFT",
        todoWidth - 22,
        0
    )

    local todoContent =
        CreateFrame(
            "Frame",
            nil,
            todoScroll
        )

    todoContent:SetWidth(
        todoWidth - 48
    )

    todoContent:SetHeight(
        1
    )

    todoScroll:SetScrollChild(
        todoContent
    )

    local activityScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            mailPage,
            "UIPanelScrollFrameTemplate"
        )

    activityScroll:SetPoint(
        "TOPLEFT",
        activityTitle,
        "BOTTOMLEFT",
        0,
        -12
    )

    activityScroll:SetPoint(
        "BOTTOMRIGHT",
        mailPage,
        "BOTTOMRIGHT",
        -22,
        0
    )

    local activityContent =
        CreateFrame(
            "Frame",
            nil,
            activityScroll
        )

    activityContent:SetWidth(
        292
    )

    activityContent:SetHeight(
        1
    )

    activityScroll:SetScrollChild(
        activityContent
    )

    frame.todoScroll =
        todoScroll
    frame.todoContent =
        todoContent
    frame.activityScroll =
        activityScroll
    frame.activityContent =
        activityContent
    frame.todoRows =
        {}
    frame.activityRows =
        {}

    if not StaticPopupDialogs[
        "WGR_CONFIRM_DISMISS_TODO"
    ]
    then
        StaticPopupDialogs[
            "WGR_CONFIRM_DISMISS_TODO"
        ] = {
            text =
                "Dismiss this To Do?\n\n%s\n\nWBGR still detects this task as incomplete. Dismissing it only hides the current reminder; a future trigger can create it again.",
            button1 =
                "Dismiss Anyway",
            button2 =
                "Cancel",
            OnAccept =
                function(
                    self,
                    data
                )
                    if data
                        and data.entry
                    then
                        WGRDismissTodoEntry(
                            data.entry
                        )
                    end
                end,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
        }
    end

    -- v0.73aa: decide whether the already-counted DISPOSE Bag copies are on
    -- their configured disposal character without rescanning Bags.
    -- WGRStorageCleanupCountCurrentMarked() captured binding counts during the
    -- same walk it already needed for the To Do count/signature. Unknown
    -- binding remains conservative and keeps the transfer action available.
    local function WGRTodoBagDisposeAlreadyAtDestination(settings,currentName,bindingCounts,markedCount)
        markedCount=tonumber(markedCount) or 0
        if markedCount<=0 or not (settings and settings.enabled) or
            type(currentName)~='string' or currentName=='' or
            type(bindingCounts)~='table' then
            return false
        end
        local known=(tonumber(bindingCounts.WARBAND) or 0)+(tonumber(bindingCounts.BOE) or 0)
        if known~=markedCount or (tonumber(bindingCounts.UNKNOWN) or 0)>0 then return false end
        local function AtCurrent(settingKey,count)
            if (tonumber(count) or 0)<=0 then return true end
            local destination=settings[settingKey]
            if destination=='CURRENT' then destination=currentName end
            if WGRDataIsCurrentCharacter then
                return WGRDataIsCurrentCharacter(destination)
            end
            return type(destination)=='string' and destination~='' and
                string.lower(destination)==string.lower(currentName)
        end
        return AtCurrent('warboundRecipient',bindingCounts.WARBAND) and
            AtCurrent('boeRecipient',bindingCounts.BOE)
    end

    -- Choose an explicit DISPOSE binding for the To Do quick action.  The
    -- Mail Router itself prepares from the selected binding *after* switching
    -- to the Blizzard Send tab.  An earlier candidate scan can incorrectly
    -- return zero, so do not require that scan if just one binding is set.
    -- With two configured destinations, preserve the existing physical-copy
    -- group selector, and refuse ambiguity instead of mailing the wrong type.
    function WGRTodoChooseDisposalMailGroup(settings,selectGroup)
        if not (settings and settings.enabled) then
            return nil,nil,'Storage Cleanup is OFF.'
        end
        local groups={}
        if settings.warboundRecipient and settings.warboundRecipient~='CURRENT' and
            (not WGRGearTransportAllowsMail or
                WGRGearTransportAllowsMail('WARBAND',settings.warboundRecipient)) then
            groups[#groups+1]={'WARBAND',settings.warboundRecipient}
        end
        if settings.boeRecipient and settings.boeRecipient~='CURRENT' and
            (not WGRGearTransportAllowsMail or
                WGRGearTransportAllowsMail('BOE',settings.boeRecipient)) then
            groups[#groups+1]={'BOE',settings.boeRecipient}
        end
        if #groups==0 then
            return nil,nil,'Choose a DISPOSE mail recipient in Storage Cleanup.'
        end
        if #groups==1 then return groups[1][1],groups[1][2] end
        local binding,recipient
        if selectGroup then binding,recipient=selectGroup() end
        if binding and recipient then return binding,recipient end
        return nil,nil,'Both disposal destinations are configured. Choose Warbound or BoE DISPOSE in Mail Router.'
    end

    -- Measure a row only after its final, wrapped text and controls exist.
    -- It uses real FontString glyph height rather than hard-coded task-type
    -- heights, so long translated messages and UI scaling are accommodated.
    function WGRTodoMeasuredRowHeight(row,entry,checkAvailable)
        local function textHeight(font,fallback)
            if not font then return 0 end
            local t=font.GetText and font:GetText()
            if not t or t=='' then return 0 end
            local h=font.GetStringHeight and font:GetStringHeight()
            if type(h)~='number' or h<=0 then h=fallback end
            return h
        end
        local titleH=textHeight(row.title,15)
        local detailH=textHeight(row.detail,13)
        local urgencyH=textHeight(row.urgency,13)
        local textBottom=2+titleH+(detailH>0 and 4+detailH or 0)
            +(urgencyH>0 and 4+urgencyH or 0)
        local controlsBottom=0
        if row.action:IsShown() then
            controlsBottom=(entry.action=='SEND_PBK' and 6 or 4)+row.action:GetHeight()
        end
        if row.action2:IsShown() then
            controlsBottom=controlsBottom+5+row.action2:GetHeight()
        end
        if checkAvailable and row.surplusCheck:IsShown() then
            controlsBottom=controlsBottom+5+row.surplusCheck:GetHeight()
        end
        if row.dismiss:IsShown() then
            controlsBottom=controlsBottom+6+row.dismiss:GetHeight()
        end
        -- Twelve pixels of consistent breathing room after the lower of
        -- the text or action stacks, including the separator line.
        return math.ceil(math.max(textBottom,controlsBottom)+12)
    end

    local function CreateTodoRow(
        index
    )
        local row =
            CreateFrame(
                "Frame",
                nil,
                todoContent
            )

        row:SetSize(
            todoWidth - 52,
            76
        )

        local title =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )

        title:SetPoint(
            "TOPLEFT",
            row,
            "TOPLEFT",
            2,
            -2
        )

        title:SetWidth(
            305
        )

        title:SetJustifyH(
            "LEFT"
        )

        local detail =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        detail:SetPoint(
            "TOPLEFT",
            title,
            "BOTTOMLEFT",
            0,
            -4
        )

        detail:SetWidth(
            305
        )

        detail:SetJustifyH(
            "LEFT"
        )

        detail:SetJustifyV(
            "TOP"
        )

        detail:SetTextColor(
            0.78,
            0.78,
            0.78
        )

        local urgency =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        urgency:SetPoint(
            "TOPLEFT",
            detail,
            "BOTTOMLEFT",
            0,
            -4
        )

        urgency:SetWidth(
            305
        )

        urgency:SetJustifyH(
            "LEFT"
        )

        local action =
            CreateFrame(
                "Button",
                nil,
                row,
                "UIPanelButtonTemplate"
            )

        action:SetSize(
            132,
            23
        )

        action:SetPoint(
            "TOPRIGHT",
            row,
            "TOPRIGHT",
            -2,
            -4
        )

        local action2 =
            CreateFrame(
                "Button",
                nil,
                row,
                "UIPanelButtonTemplate"
            )

        action2:SetSize(
            88,
            23
        )

        action2:SetPoint(
            "TOPRIGHT",
            row,
            "TOPRIGHT",
            -2,
            -32
        )

        action2:Hide()

        local surplusCheck = CreateFrame("Button",nil,row,"UIPanelButtonTemplate")
        surplusCheck:SetSize(118,23)
        surplusCheck:SetText("Check Surplus")
        surplusCheck:Hide()

        local actionHelp =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        actionHelp:SetPoint(
            "TOPRIGHT",
            row,
            "TOPRIGHT",
            -2,
            -31
        )

        actionHelp:SetWidth(
            124
        )

        actionHelp:SetJustifyH(
            "RIGHT"
        )

        actionHelp:SetTextColor(
            0.58,
            0.58,
            0.58
        )

        actionHelp:Hide()

        local dismiss =
            CreateFrame(
                "Button",
                nil,
                row,
                "UIPanelButtonTemplate"
            )

        dismiss:SetSize(
            72,
            20
        )

        dismiss:SetPoint(
            "TOPRIGHT",
            action,
            "BOTTOMRIGHT",
            0,
            -6
        )

        dismiss:SetText(
            "Dismiss"
        )

        local line =
            row:CreateTexture(
                nil,
                "ARTWORK"
            )

        line:SetColorTexture(
            1.00,
            1.00,
            1.00,
            0.09
        )

        line:SetHeight(
            1
        )

        line:SetPoint(
            "BOTTOMLEFT",
            row,
            "BOTTOMLEFT",
            0,
            1
        )

        line:SetPoint(
            "BOTTOMRIGHT",
            row,
            "BOTTOMRIGHT",
            0,
            1
        )

        row.title =
            title
        row.detail =
            detail
        row.urgency =
            urgency
        row.action =
            action
        row.action2 =
            action2
        row.surplusCheck = surplusCheck
        row.actionHelp =
            actionHelp
        row.dismiss =
            dismiss

        frame.todoRows[
            index
        ] =
            row

        return row
    end

    local function CreateActivityRow(
        index
    )
        local row =
            CreateFrame(
                "Frame",
                nil,
                activityContent
            )

        row:SetSize(
            286,
            22
        )

        local text =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        text:SetPoint(
            "TOPLEFT",
            row,
            "TOPLEFT",
            2,
            -2
        )

        text:SetWidth(
            280
        )

        text:SetJustifyH(
            "LEFT"
        )

        text:SetJustifyV(
            "TOP"
        )

        text:SetTextColor(
            0.55,
            0.55,
            0.55
        )

        row.text =
            text

        frame.activityRows[
            index
        ] =
            row

        return row
    end

    frame.UpdateTodoPage =
        function()
            InitializeDatabase()

            local entries =
                WGRTodoBuildList()

            WGRUpdateMailTabLabel(
                #entries
            )

            todoSummary:SetText(
                string.format(
                    "%d action%s need attention",
                    #entries,
                    #entries == 1
                        and ""
                        or "s"
                )
            )

            local currentName =
                UnitName("player")

            local todoOffset = 0

            for index, entry
                in ipairs(entries)
            do
                local row =
                    frame.todoRows[
                        index
                    ]
                    or CreateTodoRow(
                        index
                    )

                local cleanupOn=WGRStorageCleanupGetSettings
                    and WGRStorageCleanupGetSettings().enabled==true
                local checkAvailable=cleanupOn and
                    (entry.action=="SEND_BAGS" or entry.action=="SEND_PBK")
                -- Start with a valid size for glyph measurement; final row
                -- height is computed below, after all text/buttons are set.
                row:SetHeight(76)

                row:ClearAllPoints()
                row:SetPoint(
                    "TOPLEFT",
                    todoContent,
                    "TOPLEFT",
                    0,
                    -todoOffset
                )

                row.title:SetText(
                    entry.title
                    or "To Do"
                )

                local baseDetail =
                    entry.detail
                    or ""

                row.detail:SetText(
                    baseDetail
                )

                -- Reinitialize pooled To Do row positions so a former PBK
                -- row does not retain bank-only button anchors in BAG mode.
                row.action:SetSize(132,23)
                row.action:ClearAllPoints()
                row.action:SetPoint("TOPRIGHT",row,"TOPRIGHT",-2,-4)
                row.surplusCheck:Hide()
                row.surplusCheck:SetScript("OnClick",nil)
                row.surplusCheck:SetScript("OnEnter",nil)
                row.surplusCheck:SetScript("OnLeave",nil)
                row.action2:Hide()
                row.action2:SetScript(
                    "OnClick",
                    nil
                )
                row.action2:SetScript(
                    "OnEnter",
                    nil
                )
                row.action2:SetScript(
                    "OnLeave",
                    nil
                )

                row.dismiss:ClearAllPoints()
                row.dismiss:SetSize(
                    72,
                    20
                )
                row.dismiss:SetPoint(
                    "TOPRIGHT",
                    row.action,
                    "BOTTOMRIGHT",
                    0,
                    -6
                )

                row.urgency:SetText(
                    entry.urgency
                    or ""
                )

                if entry.kind=='DISPOSE_GEAR' then
                    -- Disposal remains fully manual. The only optional
                    -- convenience is to prepare a mail draft for a configured
                    -- recipient when an actual mailbox is open.
                    row.action2:Hide()
                elseif entry.kind=='DISPOSAL_MAIL_RETRIEVE' or entry.kind=='DISPOSAL_MAIL_RESOLVE' then
                    row.urgency:SetTextColor(.85,.85,.85)
                elseif entry.kind
                    == "MAIL_RETRIEVE"
                then
                    local r, g, b =
                        WGRMailUrgencyColor(
                            entry.remaining
                        )

                    row.urgency:SetTextColor(
                        r,
                        g,
                        b
                    )
                elseif entry.kind
                    == "INITIALIZE_SPECS"
                then
                    row.urgency:SetTextColor(
                        1.00,
                        0.72,
                        0.20
                    )
                else
                    row.urgency:SetTextColor(
                        0.62,
                        0.62,
                        0.62
                    )
                end

                row.dismiss:Show()
                row.action:Hide()
                row.actionHelp:SetText(
                    ""
                )
                row.actionHelp:Hide()

                if entry.kind=='DISPOSE_GEAR' then
                    row.actionHelp:Hide()
                    row.action2:Hide()
                    local isCurrent=(WGRDataIsCurrentCharacter and WGRDataIsCurrentCharacter(entry.character)) or
                        (currentName and entry.character and
                            string.lower(tostring(currentName))==string.lower(tostring(entry.character)))
                    local wbkTask=entry.disposeSource=='WBK'
                    if wbkTask then
                        local wbkOpen=WGRGearFinderIsWarbandBankOpen and
                            WGRGearFinderIsWarbandBankOpen()
                        row.action:Hide()
                        row.action:SetScript('OnEnter',nil)
                        row.action:SetScript('OnLeave',nil)
                        row.action:SetScript('OnClick',nil)
                        if not isCurrent then
                            row.detail:SetText(baseDetail..'\nLog onto '..tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(entry.character) or entry.character)..' and open the Warband Bank to retrieve '..(entry.count==1 and 'it.' or 'them.'))
                        elseif not wbkOpen then
                            row.detail:SetText(baseDetail..'\nOpen the Warband Bank to retrieve '..(entry.count==1 and 'it.' or 'them.')..' This reminder is based on the last verified Warband Bank state.')
                        elseif type(entry.disposeWbkRecords)=='table' and #entry.disposeWbkRecords>0 then
                            row.action:Show()
                            row.action:SetText('Move to Bags')
                            row.action:Enable()
                            row.action:SetScript('OnClick',function()
                                if not (WGRGearFinderIsWarbandBankOpen and WGRGearFinderIsWarbandBankOpen()) then return end
                                if not ((WGRDataIsCurrentCharacter and WGRDataIsCurrentCharacter(entry.character)) or
                                    (currentName and entry.character and
                                        string.lower(tostring(currentName))==string.lower(tostring(entry.character)))) then return end
                                if WGRStorageCleanupMoveRecords then
                                    local result=WGRStorageCleanupMoveRecords(entry.disposeWbkRecords,'BAGS')
                                    if result and (tonumber(result.moved) or 0)>0 and WGRRefreshTodoPage then
                                        WGRRefreshTodoPage()
                                    end
                                end
                            end)
                        else
                            row.detail:SetText(baseDetail..'\nWBGR could not confirm the live marked copy. Close and reopen the Warband Bank to refresh this reminder.')
                        end
                    else
                        -- v0.73bj: DISPOSE movement uses the exact live records
                        -- captured during To Do construction and the same shared
                        -- transport policy as ordinary routed gear.
                        local binding=entry.disposeBinding
                        local recipient=entry.disposeRecipient
                        local transport=entry.disposeTransport
                        local records=type(entry.disposeBindingRecords)=='table' and
                            entry.disposeBindingRecords or {}
                        local bagTask=entry.disposeSource=='BAG'
                        local pbkTask=entry.disposeSource=='PBK'
                        local mailboxOpen=WGRMail and WGRMail.mailboxOpen
                        local wbkOpen=WGRGearFinderIsWarbandBankOpen and
                            WGRGearFinderIsWarbandBankOpen()
                        local personalBankOpen=WGRGearFinderIsPersonalBankOpen and
                            WGRGearFinderIsPersonalBankOpen()
                        local configured=recipient and recipient~='' and binding~='UNKNOWN'
                        local atDestination=configured and
                            ((WGRDataIsCurrentCharacter and WGRDataIsCurrentCharacter(recipient)) or
                            (currentName and string.lower(tostring(currentName))==string.lower(tostring(recipient))))
                        local recipientDisplay=configured and tostring(
                            WGRDataFormatCharacterDisplayName and
                            WGRDataFormatCharacterDisplayName(recipient) or recipient) or nil

                        row.action:SetScript('OnEnter',nil)
                        row.action:SetScript('OnLeave',nil)
                        row.action:SetScript('OnClick',nil)
                        row.action2:SetScript('OnClick',nil)

                        local function MoveMarked(destination)
                            if not WGRStorageCleanupMoveRecords or #records==0 then return end
                            local result=WGRStorageCleanupMoveRecords(records,destination)
                            if result and (tonumber(result.moved) or 0)>0 and WGRRefreshTodoPage then
                                WGRRefreshTodoPage()
                            end
                        end

                        local function ShowSecondAction(text,enabled,handler)
                            row.action2:Show()
                            row.action2:SetText(text)
                            row.action2:ClearAllPoints()
                            row.action2:SetSize(132,21)
                            row.action2:SetPoint('TOPRIGHT',row.action,'BOTTOMRIGHT',0,-5)
                            row.action2:SetEnabled(enabled and true or false)
                            row.action2:SetScript('OnClick',handler)
                            row.dismiss:ClearAllPoints()
                            row.dismiss:SetPoint('TOPRIGHT',row.action2,'BOTTOMRIGHT',0,-5)
                        end

                        if atDestination then
                            row.action:Hide()
                            row.action2:Hide()
                            local markedLine=entry.count==1 and '1 item is marked DISPOSE.' or tostring(entry.count)..' items are marked DISPOSE.'
                            local finalAction
                            if binding=='BOE' then
                                finalAction=entry.count==1 and
                                    'Auction, trade, vendor, disenchant, or otherwise dispose of it when ready.' or
                                    'Auction, trade, vendor, disenchant, or otherwise dispose of them when ready.'
                            elseif binding=='WARBAND' then
                                finalAction=entry.count==1 and
                                    'Vendor, disenchant, or otherwise dispose of it when ready.' or
                                    'Vendor, disenchant, or otherwise dispose of them when ready.'
                            else
                                finalAction=entry.count==1 and
                                    'Dispose of it when ready.' or
                                    'Dispose of them when ready.'
                            end
                            row.detail:SetText(markedLine..'\n'..finalAction)
                        elseif not configured then
                            row.action:Hide()
                            row.action2:Hide()
                            row.detail:SetText(baseDetail..'\nChoose a disposal recipient in Storage Cleanup before transferring '..
                                (entry.count==1 and 'this item.' or 'these items.'))
                        elseif transport==WGR_TRANSPORT_WBK_ONLY then
                            -- Off-realm BoE: Warband Bank is the only legal
                            -- cross-realm transport. Never expose Prepare Mail.
                            row.action:Show()
                            row.action:SetText(bagTask and 'Deposit to WBK' or 'Move to WBK')
                            row.action:SetEnabled(isCurrent and wbkOpen and
                                (bagTask or personalBankOpen) and #records>0)
                            row.action:SetScript('OnClick',function()
                                if not (WGRGearFinderIsWarbandBankOpen and WGRGearFinderIsWarbandBankOpen()) then return end
                                if pbkTask and not (WGRGearFinderIsPersonalBankOpen and WGRGearFinderIsPersonalBankOpen()) then return end
                                MoveMarked('WARBAND_BANK')
                            end)
                            row.action2:Hide()
                            row.detail:SetText(baseDetail..'\nThis BoE item'..(entry.count==1 and '' or ' group')..
                                ' is assigned to off-realm '..recipientDisplay..
                                ' and cannot be mailed cross-realm. Move '..
                                (entry.count==1 and 'it' or 'them')..' through the Warband Bank.')
                            if not wbkOpen then
                                row.detail:SetText(row.detail:GetText()..'\nOpen the Warband Bank first.')
                            elseif pbkTask and not personalBankOpen then
                                row.detail:SetText(row.detail:GetText()..'\nOpen Personal Bank first.')
                            end
                        elseif bagTask then
                            -- Warbound (any realm) and same-realm BoE can use
                            -- either mail or the Warband Bank. Show both choices
                            -- explicitly so DISPOSE mirrors normal routing.
                            row.action:Show()
                            row.action:SetText('Prepare Mail')
                            row.action:SetEnabled(isCurrent and mailboxOpen and
                                WGRMailPrepareDisposalDraft~=nil)
                            row.action:SetScript('OnClick',function()
                                if not WGRMailPrepareDisposalDraft then return end
                                local ok,why=WGRMailPrepareDisposalDraft(recipient,binding)
                                if not ok and why then
                                    print('|cffffaa00WBGR:|r '..tostring(why))
                                elseif ok and C_Timer and C_Timer.After then
                                    -- Replacement mailbox UIs such as TSM do not expose
                                    -- Blizzard's Send Mail frame. The draft is prepared in
                                    -- WBGR's fallback sender, so surface that UI immediately
                                    -- instead of leaving a successful Prepare Mail action
                                    -- apparently doing nothing. Native Blizzard mailbox
                                    -- behavior remains unchanged.
                                    C_Timer.After(0,function()
                                        if WGRMailOpenRouterManual and
                                            WGRMailIsUsingBlizzardSendUI and
                                            not WGRMailIsUsingBlizzardSendUI() then
                                            WGRMailOpenRouterManual()
                                        end
                                    end)
                                end
                            end)
                            ShowSecondAction('Deposit to WBK',
                                isCurrent and wbkOpen and #records>0,
                                function()
                                    if not (WGRGearFinderIsWarbandBankOpen and WGRGearFinderIsWarbandBankOpen()) then return end
                                    MoveMarked('WARBAND_BANK')
                                end)
                            row.detail:SetText(baseDetail..'\nMail '..
                                (entry.count==1 and 'it' or 'them')..' to '..recipientDisplay..
                                ', or deposit '..(entry.count==1 and 'it' or 'them')..
                                ' into the Warband Bank.')
                        elseif pbkTask then
                            -- PBK copies cannot be mailed directly. For a
                            -- mail-capable destination offer direct WBK movement
                            -- or a move to Bags so the user may mail them.
                            row.action:Show()
                            row.action:SetText('Move to WBK')
                            row.action:SetEnabled(isCurrent and personalBankOpen and
                                wbkOpen and #records>0)
                            row.action:SetScript('OnClick',function()
                                if not (WGRGearFinderIsPersonalBankOpen and WGRGearFinderIsPersonalBankOpen()) then return end
                                if not (WGRGearFinderIsWarbandBankOpen and WGRGearFinderIsWarbandBankOpen()) then return end
                                MoveMarked('WARBAND_BANK')
                            end)
                            ShowSecondAction('Move to Bags',
                                isCurrent and personalBankOpen and #records>0,
                                function()
                                    if not (WGRGearFinderIsPersonalBankOpen and WGRGearFinderIsPersonalBankOpen()) then return end
                                    MoveMarked('BAGS')
                                end)
                            row.detail:SetText(baseDetail..'\nMove '..
                                (entry.count==1 and 'it' or 'them')..
                                ' to the Warband Bank, or move '..
                                (entry.count==1 and 'it' or 'them')..
                                ' to Bags to mail to '..recipientDisplay..'.')
                            if not personalBankOpen then
                                row.detail:SetText(row.detail:GetText()..'\nOpen Personal Bank first.')
                            end
                        else
                            row.action:Hide()
                            row.action2:Hide()
                        end
                    end
                elseif entry.kind=='DISPOSAL_MAIL_RETRIEVE' then
                    row.action:Show()
                    row.action2:Hide()
                    row.action:SetText('Retrieve Mail')
                    local isCurrent=(WGRDataIsCurrentCharacter and WGRDataIsCurrentCharacter(entry.character)) or
                        (currentName and entry.character and
                            string.lower(tostring(currentName))==string.lower(tostring(entry.character)))
                    row.action:SetEnabled(not not (isCurrent and WGRMail and WGRMail.mailboxOpen and
                        WGRDisposalMailRetrieveTrackedForCurrent~=nil))
                    if not isCurrent then
                        row.detail:SetText(baseDetail..'\nLog onto '..tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(entry.character) or entry.character)..' and open the mailbox.')
                    elseif not (WGRMail and WGRMail.mailboxOpen) then
                        row.detail:SetText(baseDetail..'\nOpen a mailbox to retrieve the physical copies.')
                    end
                    row.action:SetScript('OnClick',function()
                        if WGRDisposalMailRetrieveTrackedForCurrent then
                            WGRDisposalMailRetrieveTrackedForCurrent()
                        end
                    end)
                    row.dismiss:ClearAllPoints()
                    row.dismiss:SetPoint('TOPRIGHT',row.action,'BOTTOMRIGHT',0,-5)
                elseif entry.kind=='DISPOSAL_MAIL_RESOLVE' then
                    row.action:Show()
                    row.action2:Show()
                    row.action:SetText('Resolve Records')
                    row.action2:SetText('Review Copies')
                    row.action2:ClearAllPoints()
                    row.action2:SetSize(132,21)
                    row.action2:SetPoint('TOPRIGHT',row.action,'BOTTOMRIGHT',0,-5)
                    local isCurrent=(WGRDataIsCurrentCharacter and WGRDataIsCurrentCharacter(entry.character)) or
                        (currentName and entry.character and
                            string.lower(tostring(currentName))==string.lower(tostring(entry.character)))
                    local mailboxOpen=WGRMail and WGRMail.mailboxOpen
                    row.action:SetEnabled(not not (isCurrent and mailboxOpen and
                        WGRDisposalMailRequestResolveStale~=nil))
                    row.action2:SetEnabled(isCurrent and cleanupOn and true or false)
                    if not isCurrent then
                        row.detail:SetText(baseDetail..'\nLog onto '..tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(entry.character) or entry.character)..' and open the mailbox before resolving these records.')
                    elseif not mailboxOpen then
                        row.detail:SetText(baseDetail..'\nOpen the mailbox so WBGR can confirm the tracked mail is still absent.')
                    end
                    row.action:SetScript('OnClick',function()
                        if not WGRDisposalMailRequestResolveStale then return end
                        local ok,why=WGRDisposalMailRequestResolveStale(entry.disposalMailBatchIds)
                        if not ok and why then print('|cffffaa00WBGR:|r '..tostring(why)) end
                    end)
                    row.action2:SetScript('OnClick',function()
                        if WGRDisposalMailReviewCurrentCopies then
                            WGRDisposalMailReviewCurrentCopies() end
                    end)
                    row.dismiss:ClearAllPoints()
                    row.dismiss:SetPoint('TOPRIGHT',row.action2,'BOTTOMRIGHT',0,-5)
                    row.detail:SetText(row.detail:GetText()..'\nResolve closes only the stale transfer records after confirmation; it does not change any item.')
                elseif entry.kind
                    == "MAIL_RETRIEVE"
                then
                    row.action:Show()
                    row.action:SetText(
                        "Retrieve Mail"
                    )

                    local isCurrent =
                        WGRDataIsCurrentCharacter
                        and WGRDataIsCurrentCharacter(entry.character)
                        or (
                            currentName
                            and string.lower(tostring(currentName))
                                == string.lower(tostring(entry.character))
                        )

                    local mailboxOpen =
                        WGRMail
                        and WGRMail.mailboxOpen

                    row.action:SetEnabled(
                        isCurrent
                        and mailboxOpen
                    )

                    if not isCurrent then
                        row.detail:SetText(
                            baseDetail
                            .. "\nLog onto "
                            .. tostring(
                                WGRDataFormatCharacterDisplayName
                                and WGRDataFormatCharacterDisplayName(entry.character)
                                or entry.character
                            )
                            .. " and open a mailbox."
                        )
                    elseif not mailboxOpen then
                        row.detail:SetText(
                            baseDetail
                            .. "\nOpen a mailbox first."
                        )
                    end

                    row.action:SetScript(
                        "OnClick",
                        function()
                            if WGRMailRetrieveTrackedForCurrent then
                                WGRMailRetrieveTrackedForCurrent()
                            end
                        end
                    )

                elseif entry.action
                    == "SEND_BAGS"
                    or entry.action
                    == "SEND_CONTEXT"
                then
                    row.action:Show()

                    local isCurrent =
                        WGRDataIsCurrentCharacter
                        and WGRDataIsCurrentCharacter(entry.character)
                        or (
                            currentName
                            and string.lower(tostring(currentName))
                                == string.lower(tostring(entry.character))
                        )

                    local mailboxOpen =
                        WGRMail
                        and WGRMail.mailboxOpen

                    local warbandOpen =
                        WGRGearFinderIsWarbandBankOpen
                        and WGRGearFinderIsWarbandBankOpen()

                    row.action:SetScript(
                        "OnEnter",
                        function(self)
                            GameTooltip:SetOwner(
                                self,
                                "ANCHOR_RIGHT"
                            )

                            if mailboxOpen then
                                GameTooltip:AddLine(
                                    "Open Mail Router",
                                    1.00,
                                    0.82,
                                    0.00
                                )
                                GameTooltip:AddLine(
                                    "Open the Mail Router for this character's routed items.",
                                    1.00,
                                    1.00,
                                    1.00
                                )
                            elseif warbandOpen then
                                GameTooltip:AddLine(
                                    "Deposit to WBK",
                                    1.00,
                                    0.82,
                                    0.00
                                )
                                GameTooltip:AddLine(
                                    "Deposit this character's routed items into the Warband Bank.",
                                    1.00,
                                    1.00,
                                    1.00
                                )
                            else
                                GameTooltip:AddLine(
                                    "Mail or WBK",
                                    1.00,
                                    0.82,
                                    0.00
                                )
                                GameTooltip:AddLine(
                                    "Open a mailbox or the Warband Bank to continue.",
                                    0.85,
                                    0.85,
                                    0.85
                                )
                            end

                            GameTooltip:Show()
                        end
                    )

                    row.action:SetScript(
                        "OnLeave",
                        function()
                            GameTooltip:Hide()
                        end
                    )

                    if not isCurrent then
                        row.action:SetText(
                            "Mail or WBK"
                        )
                        row.action:Disable()
                        row.detail:SetText(
                            baseDetail
                            .. "\nLog onto "
                            .. tostring(
                                WGRDataFormatCharacterDisplayName
                                and WGRDataFormatCharacterDisplayName(entry.character)
                                or entry.character
                            )
                            .. " first."
                        )
                        row.action:SetScript(
                            "OnClick",
                            nil
                        )
                    elseif mailboxOpen then
                        row.action:SetText(
                            "Open Mail Router"
                        )
                        row.action:Enable()
                        row.action:SetScript(
                            "OnClick",
                            function()
                                if WGRMailOpenRouterManual then
                                    WGRMailOpenRouterManual()
                                end
                            end
                        )
                    elseif warbandOpen then
                        row.action:SetText(
                            "Deposit to WBK"
                        )
                        row.action:Enable()
                        row.action:SetScript(
                            "OnClick",
                            function()
                                if WGRGearFinderDepositCurrentOutgoingToWarband then
                                    WGRGearFinderDepositCurrentOutgoingToWarband(
                                        WGR_TRANSPORT_MAIL_OR_WBK
                                    )
                                end
                            end
                        )
                    else
                        row.action:SetText(
                            "Mail or WBK"
                        )
                        row.action:Disable()
                        row.action:SetScript(
                            "OnClick",
                            nil
                        )
                    end

                elseif entry.action
                    == "WBK_ONLY_BAGS"
                then
                    row.action:Show()

                    local isCurrent =
                        WGRDataIsCurrentCharacter
                        and WGRDataIsCurrentCharacter(entry.character)
                        or false
                    local warbandOpen =
                        WGRGearFinderIsWarbandBankOpen
                        and WGRGearFinderIsWarbandBankOpen()

                    row.action:SetText("Deposit to WBK")
                    row.action:SetEnabled(isCurrent and warbandOpen)

                    if not isCurrent then
                        row.detail:SetText(
                            baseDetail
                            .. "\nLog onto "
                            .. tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(entry.character) or entry.character)
                            .. " first."
                        )
                    elseif not warbandOpen then
                        row.detail:SetText(
                            baseDetail
                            .. "\nOpen the Warband Bank first."
                        )
                    end

                    row.action:SetScript(
                        "OnClick",
                        function()
                            if WGRGearFinderDepositCurrentOutgoingToWarband then
                                WGRGearFinderDepositCurrentOutgoingToWarband(
                                    WGR_TRANSPORT_WBK_ONLY
                                )
                            end
                        end
                    )

                elseif entry.action
                    == "SEND_PBK"
                then
                    row.action:Show()
                    row.action2:Show()

                    local isCurrent =
                        WGRDataIsCurrentCharacter
                        and WGRDataIsCurrentCharacter(entry.character)
                        or (
                            currentName
                            and string.lower(tostring(currentName))
                                == string.lower(tostring(entry.character))
                        )

                    local personalBankOpen =
                        WGRGearFinderIsPersonalBankOpen
                        and WGRGearFinderIsPersonalBankOpen()

                    local warbandOpen =
                        WGRGearFinderIsWarbandBankOpen
                        and WGRGearFinderIsWarbandBankOpen()

                    -- PBK entries are taller so the source-specific
                    -- actions form one clean vertical action column.
                    row.action:SetSize(
                        118,
                        23
                    )
                    row.action:ClearAllPoints()
                    row.action:SetPoint(
                        "TOPRIGHT",
                        row,
                        "TOPRIGHT",
                        -2,
                        -6
                    )

                    row.action2:SetSize(
                        118,
                        23
                    )
                    row.action2:ClearAllPoints()
                    row.action2:SetPoint(
                        "TOPRIGHT",
                        row.action,
                        "BOTTOMRIGHT",
                        0,
                        -5
                    )

                    row.dismiss:ClearAllPoints()
                    row.dismiss:SetSize(
                        88,
                        20
                    )
                    row.dismiss:SetPoint(
                        "TOPRIGHT",
                        row.action2,
                        "BOTTOMRIGHT",
                        0,
                        -5
                    )

                    if not isCurrent then
                        row.action:SetText(
                            "Open PBK"
                        )
                        row.action:Disable()
                        row.action2:SetText(
                            "Move to Bags"
                        )
                        row.action2:Disable()
                        row.detail:SetText(
                            baseDetail
                            .. "\nLog onto "
                            .. tostring(
                                WGRDataFormatCharacterDisplayName
                                and WGRDataFormatCharacterDisplayName(entry.character)
                                or entry.character
                            )
                            .. " and open Personal Bank."
                        )
                    elseif not personalBankOpen then
                        row.action:SetText(
                            "Open PBK"
                        )
                        row.action:Disable()
                        row.action2:SetText(
                            "Move to Bags"
                        )
                        row.action2:Disable()
                        row.detail:SetText(
                            baseDetail
                            .. "\nOpen Personal Bank to continue."
                        )
                    else
                        row.action:SetText(
                            "Move to WBK"
                        )
                        if warbandOpen then
                            row.action:Enable()
                        else
                            row.action:Disable()
                        end

                        row.action2:SetText(
                            "Move to Bags"
                        )
                        row.action2:Enable()

                        row.action:SetScript(
                            "OnClick",
                            function()
                                if WGRGearFinderDepositCurrentPersonalBankOutgoingToWarband then
                                    WGRGearFinderDepositCurrentPersonalBankOutgoingToWarband(
                                        WGR_TRANSPORT_MAIL_OR_WBK
                                    )
                                end
                            end
                        )

                        row.action2:SetScript(
                            "OnClick",
                            function()
                                if WGRGearFinderMoveCurrentPersonalBankOutgoingToBags then
                                    WGRGearFinderMoveCurrentPersonalBankOutgoingToBags(
                                        WGR_TRANSPORT_MAIL_OR_WBK
                                    )
                                end
                            end
                        )
                    end

                    row.action:SetScript(
                        "OnEnter",
                        function(self)
                            GameTooltip:SetOwner(
                                self,
                                "ANCHOR_RIGHT"
                            )
                            GameTooltip:AddLine(
                                warbandOpen
                                and "Move to WBK"
                                or "Open Warband Bank",
                                1.00,
                                0.82,
                                0.00
                            )
                            GameTooltip:AddLine(
                                warbandOpen
                                and "Move routed Personal Bank items directly into shared Warband Bank storage."
                                or "Warband Bank must be available to use the preferred direct move.",
                                0.90,
                                0.90,
                                0.90
                            )
                            GameTooltip:Show()
                        end
                    )

                    row.action:SetScript(
                        "OnLeave",
                        function()
                            GameTooltip:Hide()
                        end
                    )

                    row.action2:SetScript(
                        "OnEnter",
                        function(self)
                            GameTooltip:SetOwner(
                                self,
                                "ANCHOR_RIGHT"
                            )
                            GameTooltip:AddLine(
                                "Move to Bags",
                                1.00,
                                0.82,
                                0.00
                            )
                            GameTooltip:AddLine(
                                "Move routed Personal Bank items to Bags so they can be mailed onward if needed.",
                                0.90,
                                0.90,
                                0.90
                            )
                            GameTooltip:Show()
                        end
                    )

                    row.action2:SetScript(
                        "OnLeave",
                        function()
                            GameTooltip:Hide()
                        end
                    )

                elseif entry.action
                    == "WBK_ONLY_PBK"
                then
                    row.action:Show()

                    local isCurrent =
                        WGRDataIsCurrentCharacter
                        and WGRDataIsCurrentCharacter(entry.character)
                        or false
                    local personalBankOpen =
                        WGRGearFinderIsPersonalBankOpen
                        and WGRGearFinderIsPersonalBankOpen()
                    local warbandOpen =
                        WGRGearFinderIsWarbandBankOpen
                        and WGRGearFinderIsWarbandBankOpen()

                    row.action:SetText("Move to WBK")
                    row.action:SetEnabled(
                        isCurrent
                        and personalBankOpen
                        and warbandOpen
                    )

                    if not isCurrent then
                        row.detail:SetText(
                            baseDetail
                            .. "\nLog onto "
                            .. tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(entry.character) or entry.character)
                            .. " first."
                        )
                    elseif not personalBankOpen then
                        row.detail:SetText(
                            baseDetail
                            .. "\nOpen Personal Bank first."
                        )
                    elseif not warbandOpen then
                        row.detail:SetText(
                            baseDetail
                            .. "\nOpen the Warband Bank first."
                        )
                    end

                    row.action:SetScript(
                        "OnClick",
                        function()
                            if WGRGearFinderDepositCurrentPersonalBankOutgoingToWarband then
                                WGRGearFinderDepositCurrentPersonalBankOutgoingToWarband(
                                    WGR_TRANSPORT_WBK_ONLY
                                )
                            end
                        end
                    )

                elseif entry.action
                    == "GEAR_FINDER"
                then
                    row.action:Show()
                    row.action:SetText(
                        "Open Gear Finder"
                    )
                    row.action:Enable()
                    row.detail:SetText(
                        baseDetail
                        .. "\nOpen Gear Finder and scan the Warband Bank to update this count."
                    )
                    row.action:SetScript(
                        "OnClick",
                        function()
                            WGRShowMainTab(
                                "GEAR_FINDER"
                            )
                        end
                    )
                end

                if checkAvailable then
                    row.surplusCheck:Show()
                    row.surplusCheck:ClearAllPoints()
                    row.surplusCheck:SetPoint("TOPRIGHT",
                        entry.action=="SEND_PBK" and row.action2 or row.action,
                        "BOTTOMRIGHT",0,-5)
                    row.surplusCheck:SetEnabled(true)
                    row.surplusCheck:SetScript("OnClick",function()
                        WGRShowMainTab("GEAR_FINDER")
                        if WGRMailTracker.frame and WGRMailTracker.frame.ShowGearFinderView then
                            WGRMailTracker.frame.ShowGearFinderView("CLEANUP")
                        end
                    end)
                    row.surplusCheck:SetScript("OnEnter",function(self)
                        GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
                        GameTooltip:AddLine("Check Surplus",1,0.82,0)
                        GameTooltip:AddLine("Open Storage Cleanup to check these outgoing items for possible excess gear. Review CLEAN UP results and choose what to mark DISPOSE manually; nothing is marked automatically from this To Do button.",1,1,1,true)
                        GameTooltip:Show()
                    end)
                    row.surplusCheck:SetScript("OnLeave",function() GameTooltip:Hide() end)
                    row.dismiss:ClearAllPoints()
                    row.dismiss:SetPoint("TOPRIGHT",row.surplusCheck,"BOTTOMRIGHT",0,-5)
                end

                row.dismiss:SetScript(
                    "OnClick",
                    function()
                        StaticPopup_Show(
                            "WGR_CONFIRM_DISMISS_TODO",
                            entry.title
                                or "This task",
                            nil,
                            {
                                entry =
                                    entry,
                            }
                        )
                    end
                )

                local measuredHeight=WGRTodoMeasuredRowHeight(row,entry,checkAvailable)
                row:SetHeight(measuredHeight)
                todoOffset=todoOffset+measuredHeight
                row:Show()
            end

            for index =
                #entries + 1,
                #frame.todoRows
            do
                frame.todoRows[
                    index
                ]:Hide()
            end

            todoContent:SetHeight(
                math.max(
                    1,
                    todoOffset
                )
            )

            if todoScroll.UpdateScrollChildRect then
                todoScroll:UpdateScrollChildRect()
            end

            if #entries == 0 then
                todoSummary:SetText(
                    "Nothing needs attention."
                )
            end

            local activity =
                WarboundGearRouterDB.recentActivity
                or {}

            for index, entry
                in ipairs(activity)
            do
                local row =
                    frame.activityRows[
                        index
                    ]
                    or CreateActivityRow(
                        index
                    )

                row:ClearAllPoints()
                row:SetPoint(
                    "TOPLEFT",
                    activityContent,
                    "TOPLEFT",
                    0,
                    -(
                        (index - 1)
                        * 24
                    )
                )

                row.text:SetText(
                    entry.text
                    or ""
                )

                row:Show()
            end

            for index =
                #activity + 1,
                #frame.activityRows
            do
                frame.activityRows[
                    index
                ]:Hide()
            end

            activityContent:SetHeight(
                math.max(
                    1,
                    #activity * 24
                )
            )

            if activityScroll.UpdateScrollChildRect then
                activityScroll:UpdateScrollChildRect()
            end

            if #activity == 0 then
                activitySummary:SetText(
                    "No recent activity yet."
                )
            else
                activitySummary:SetText(
                    ""
                )
            end

            WGRUpdateOpenRouterButton()
        end

    mailPage:SetScript(
        "OnShow",
        function()
            -- v0.73as: the To Do page already retains its last rendered rows
            -- while hidden. Do not redraw or route synchronously as the main
            -- window is being shown. If inventory made the snapshot dirty,
            -- refresh it on the next frame so the window paints first.
            if not (C_Timer and C_Timer.After) then
                if WGRMailRefreshCurrentTodoSnapshot then
                    WGRMailRefreshCurrentTodoSnapshot(false)
                else
                    frame.UpdateTodoPage()
                end
                return
            end

            C_Timer.After(0,function()
                if not frame:IsShown() or not mailPage:IsVisible() then return end
                if WGRMailRefreshCurrentTodoSnapshot then
                    WGRMailRefreshCurrentTodoSnapshot(false)
                else
                    frame.UpdateTodoPage()
                end
            end)
        end
    )

    -- v0.73at: defer initial To Do population to the single authoritative
    -- tracker refresh after WGRMailTracker.frame is assigned below. Building
    -- it here and again at the end of frame construction duplicated first-open
    -- work before the window could paint.

    local WGRRosterSortLabels = {
        PRIORITY = "Priority",
        HOLDERS = "Gear Holders",
        NAME = "Name",
        LEVEL = "Level",
        CLASS = "Class",
        PLAYTIME = "Playtime",
        ILVL = "Item Level",
        STATUS = "Status",
    }

    local function WGRRosterPriorityIndex(priority)
        local positions = {}

        for index, name in ipairs(priority) do
            positions[string.lower(name)] = index
        end

        return positions
    end

    local function WGRRosterLevel(characterName)
        local character = FindCharacterByName(characterName)

        if character
            and WGRDataProviderHas("GetCharacterLevel")
        then
            return WGRDataGetCharacterLevel(character) or 0
        end

        return 0
    end

    local function WGRRosterClass(characterName)
        local character = FindCharacterByName(characterName)
        return WGRGetRosterClassName(characterName, character) or ""
    end

    local function WGRRosterPlaytime(characterName)
        local character = FindCharacterByName(characterName)

        if character
            and WGRDataProviderHas("GetRealPlayTime")
        then
            return WGRDataGetRealPlayTime(character) or 0
        end

        return 0
    end


    local WGRAverageItemLevelSlots = {
        1,  -- Head
        2,  -- Neck
        3,  -- Shoulder
        5,  -- Chest
        6,  -- Waist
        7,  -- Legs
        8,  -- Feet
        9,  -- Wrist
        10, -- Hands
        11, -- Finger 1
        12, -- Finger 2
        13, -- Trinket 1
        14, -- Trinket 2
        15, -- Back
        16, -- Main Hand
        17, -- Off Hand
    }

    local function WGRRosterItemLevel(characterName)
        local character =
            FindCharacterByName(
                characterName
            )

        if not character then
            return 0
        end

        -- Prefer the active character-data provider average when available.
        if WGRDataProviderHas("GetAverageItemLevel")
        then
            local ok, value =
                pcall(
                    WGRDataGetAverageItemLevel,
                    character
                )

            if ok
                and tonumber(value)
                and tonumber(value) > 0
            then
                return tonumber(value)
            end
        end

        local total = 0
        local count = 0
        local mainHandLevel = nil
        local mainHandTwoHanded = false

        for _, slotID
            in ipairs(
                WGRAverageItemLevelSlots
            )
        do
            local item =
                GetStoredItem(
                    character,
                    slotID
                )

            if item then
                local level =
                    GetItemLevel(
                        item
                    )

                if level then
                    total =
                        total + level
                    count =
                        count + 1

                    if slotID == 16 then
                        mainHandLevel =
                            level

                        local _, _, _, equipLoc =
                            GetInstantItemInfo(
                                item
                            )

                        mainHandTwoHanded =
                            equipLoc == "INVTYPE_2HWEAPON"
                            or equipLoc == "INVTYPE_RANGED"
                            or equipLoc == "INVTYPE_RANGEDRIGHT"
                    end
                else
                    -- Unknown saved item: treat as empty for a stable
                    -- low-geared-first sort rather than inventing ilvl.
                    count =
                        count + 1
                end
            else
                if slotID == 17
                    and mainHandTwoHanded
                    and mainHandLevel
                then
                    -- A two-handed weapon effectively fills the weapon
                    -- setup for average-item-level purposes.
                    total =
                        total + mainHandLevel
                    count =
                        count + 1
                else
                    count =
                        count + 1
                end
            end
        end

        if count <= 0 then
            return 0
        end

        return total / count
    end

    local function WGRFormatRosterPlaytime(seconds)
        seconds =
            tonumber(seconds)
            or 0

        if seconds <= 0 then
            return "?"
        end

        local hours =
            math.floor(
                (seconds / 3600)
                + 0.5
            )

        if hours < 24 then
            return
                tostring(hours)
                .. "h"
        end

        local days =
            math.floor(
                (hours / 24)
                + 0.5
            )

        return
            tostring(days)
            .. "d"
    end

    local function WGRGetRosterView(priority)
        local view = {}

        for _, name in ipairs(priority) do
            table.insert(view, name)
        end

        local mode =
            WarboundGearRouterDB.interface.rosterViewSort
            or "PRIORITY"

        if mode == "PRIORITY" then
            local directions =
                WarboundGearRouterDB.interface.rosterSortDirections
                or {}

            if directions.PRIORITY == "DESC" then
                local reversed = {}

                for i = #view, 1, -1 do
                    table.insert(
                        reversed,
                        view[i]
                    )
                end

                return reversed
            end

            return view
        end

        local priorityIndex =
            WGRRosterPriorityIndex(priority)

        if mode == "HOLDERS" then
            table.sort(
                view,
                function(a, b)
                    local aSummary =
                        WGRRosterHeldGearSummary(
                            a
                        )

                    local bSummary =
                        WGRRosterHeldGearSummary(
                            b
                        )

                    local aHolder =
                        aSummary
                        and (
                            tonumber(
                                aSummary.total
                            )
                            or 0
                        ) > 0
                        or false

                    local bHolder =
                        bSummary
                        and (
                            tonumber(
                                bSummary.total
                            )
                            or 0
                        ) > 0
                        or false

                    if aHolder
                        ~= bHolder
                    then
                        return aHolder
                    end

                    return
                        (
                            priorityIndex[
                                string.lower(a)
                            ]
                            or 9999
                        )
                        <
                        (
                            priorityIndex[
                                string.lower(b)
                            ]
                            or 9999
                        )
                end
            )

            return view
        end

        table.sort(
            view,
            function(a, b)
                local aKey
                local bKey

                if mode == "NAME" then
                    aKey = string.lower(a)
                    bKey = string.lower(b)
                elseif mode == "LEVEL" then
                    aKey = WGRRosterLevel(a)
                    bKey = WGRRosterLevel(b)
                elseif mode == "CLASS" then
                    aKey = string.lower(WGRRosterClass(a))
                    bKey = string.lower(WGRRosterClass(b))
                elseif mode == "PLAYTIME" then
                    aKey = WGRRosterPlaytime(a)
                    bKey = WGRRosterPlaytime(b)
                elseif mode == "ILVL" then
                    aKey = WGRRosterItemLevel(a)
                    bKey = WGRRosterItemLevel(b)
                elseif mode == "STATUS" then
                    aKey = WGRIsCharacterIgnored(a) and 1 or 0
                    bKey = WGRIsCharacterIgnored(b) and 1 or 0
                end

                if aKey == bKey then
                    return
                        (priorityIndex[string.lower(a)] or 9999)
                        <
                        (priorityIndex[string.lower(b)] or 9999)
                end

                local directions =
                    WarboundGearRouterDB.interface.rosterSortDirections
                    or {}

                local direction =
                    directions[mode]
                    or "ASC"

                if direction == "DESC" then
                    return aKey > bKey
                end

                return aKey < bKey
            end
        )

        return view
    end

    -- ========================================================
    -- ROSTER PAGE
    -- ========================================================
    local rosterPage =
        CreateFrame(
            "Frame",
            nil,
            frame
        )

    rosterPage:SetAllPoints(
        mailPage
    )

    rosterPage:Hide()

    frame.rosterPage =
        rosterPage

    local rosterTitle =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    rosterTitle:SetPoint(
        "TOPLEFT",
        rosterPage,
        "TOPLEFT",
        0,
        0
    )

    rosterTitle:SetText(
        "Global Routing Priority"
    )

    local rosterCount =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    rosterCount:SetPoint(
        "TOPRIGHT",
        rosterPage,
        "TOPRIGHT",
        -6,
        0
    )

    rosterCount:SetTextColor(
        0.72,
        0.72,
        0.72
    )

    rosterCount:SetText(
        tostring(#GetRoutingPriority())
            .. " characters"
    )

    frame.rosterCount =
        rosterCount

    local rosterViewLabel =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    rosterViewLabel:SetPoint(
        "TOPLEFT",
        rosterPage,
        "TOPLEFT",
        0,
        -66
    )

    rosterViewLabel:SetText(
        "View / Sort By"
    )

    local rosterViewDropdown =
        CreateWGRDropdown(
            rosterPage,
            130,
            22
        )

    rosterViewDropdown:SetPoint(
        "LEFT",
        rosterViewLabel,
        "RIGHT",
        12,
        0
    )

    local WGRUpdateDirectionDropdown

    local function WGRUpdateRosterViewDropdown()
        local mode =
            WarboundGearRouterDB.interface.rosterViewSort
            or "PRIORITY"

        rosterViewDropdown:SetValueText(
            WGRRosterSortLabels[mode]
            or "Priority"
        )
    end

    rosterViewDropdown:SetScript(
        "OnClick",
        function(self)
            MenuUtil.CreateContextMenu(
                self,
                function(ownerRegion, rootDescription)
                    rootDescription:CreateTitle(
                        "View / Sort By"
                    )

                    for _, mode in ipairs({
                        "PRIORITY",
                        "HOLDERS",
                        "NAME",
                        "LEVEL",
                        "CLASS",
                        "PLAYTIME",
                        "ILVL",
                        "STATUS",
                    }) do
                        local value = mode

                        rootDescription:CreateRadio(
                            WGRRosterSortLabels[value],
                            function()
                                return
                                    WarboundGearRouterDB.interface.rosterViewSort
                                    == value
                            end,
                            function()
                                WarboundGearRouterDB.interface.rosterViewSort =
                                    value
                                WGRUpdateRosterViewDropdown()
                                WGRUpdateDirectionDropdown()
                                frame.UpdateRoster()
                            end
                        )
                    end
                end
            )
        end
    )

    WGRUpdateRosterViewDropdown()

    local directionLabel =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    directionLabel:SetPoint(
        "LEFT",
        rosterViewDropdown,
        "RIGHT",
        18,
        0
    )

    directionLabel:SetText(
        "Direction"
    )

    local directionDropdown =
        CreateWGRDropdown(
            rosterPage,
            120,
            22
        )

    directionDropdown:SetPoint(
        "LEFT",
        directionLabel,
        "RIGHT",
        10,
        0
    )

    local directionNames = {
        ASC = "Ascending",
        DESC = "Descending",
    }

    WGRUpdateDirectionDropdown = function()
        local mode =
            WarboundGearRouterDB.interface.rosterViewSort
            or "PRIORITY"

        local directions =
            WarboundGearRouterDB.interface.rosterSortDirections
            or {}

        if mode == "HOLDERS" then
            directionDropdown:SetValueText(
                "Priority order"
            )
            directionDropdown:Disable()
            return
        end

        directionDropdown:Enable()

        local direction =
            directions[mode]
            or "ASC"

        directionDropdown:SetValueText(
            directionNames[direction]
            or "Ascending"
        )
    end

    directionDropdown:SetScript(
        "OnClick",
        function(self)
            MenuUtil.CreateContextMenu(
                self,
                function(ownerRegion, rootDescription)
                    rootDescription:CreateTitle(
                        "Sort Direction"
                    )

                    local mode =
                        WarboundGearRouterDB.interface.rosterViewSort
                        or "PRIORITY"

                    for _, direction
                        in ipairs({
                            "ASC",
                            "DESC",
                        })
                    do
                        local value =
                            direction

                        rootDescription:CreateRadio(
                            directionNames[value],
                            function()
                                local directions =
                                    WarboundGearRouterDB.interface.rosterSortDirections
                                    or {}

                                return
                                    directions[mode]
                                    == value
                            end,
                            function()
                                WarboundGearRouterDB.interface.rosterSortDirections =
                                    WarboundGearRouterDB.interface.rosterSortDirections
                                    or {}

                                WarboundGearRouterDB.interface.rosterSortDirections[mode] =
                                    value

                                WGRUpdateDirectionDropdown()
                                frame.UpdateRoster()
                            end
                        )
                    end
                end
            )
        end
    )

    WGRUpdateDirectionDropdown()

    local rosterViewHelp =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    rosterViewHelp:SetPoint(
        "LEFT",
        directionDropdown,
        "RIGHT",
        14,
        0
    )

    rosterViewHelp:SetTextColor(
        0.68,
        0.68,
        0.68
    )

    rosterViewHelp:SetText(
        "View sorting does not change priority."
    )

    local priorityToolsLabel =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    priorityToolsLabel:SetPoint(
        "TOPLEFT",
        rosterPage,
        "TOPLEFT",
        0,
        -38
    )

    priorityToolsLabel:SetText(
        "Priority Tools"
    )

    local restorePriorityButton =
        CreateFrame(
            "Button",
            nil,
            rosterPage,
            "UIPanelButtonTemplate"
        )

    restorePriorityButton:SetSize(
        142,
        22
    )

    restorePriorityButton:SetPoint(
        "LEFT",
        priorityToolsLabel,
        "RIGHT",
        10,
        0
    )

    restorePriorityButton:SetText(
        "Restore Previous"
    )

    frame.restorePriorityButton =
        restorePriorityButton

    local setPriorityFromViewButton =
        CreateFrame(
            "Button",
            nil,
            rosterPage,
            "UIPanelButtonTemplate"
        )

    setPriorityFromViewButton:SetSize(
        158,
        22
    )

    setPriorityFromViewButton:SetPoint(
        "LEFT",
        restorePriorityButton,
        "RIGHT",
        8,
        0
    )

    setPriorityFromViewButton:SetText(
        "Set From Current View"
    )

    frame.setPriorityFromViewButton =
        setPriorityFromViewButton

    local dragHint =
        rosterPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    dragHint:SetPoint(
        "LEFT",
        setPriorityFromViewButton,
        "RIGHT",
        10,
        0
    )

    dragHint:SetTextColor(
        0.68,
        0.68,
        0.68
    )

    dragHint:SetText(
        ""
    )

    local function WGRUpdatePriorityTools()
        local hasBackup =
            WGRHasPriorityBackup()

        restorePriorityButton:SetEnabled(
            hasBackup
        )

        if hasBackup then
            restorePriorityButton:SetAlpha(
                1.00
            )
        else
            restorePriorityButton:SetAlpha(
                0.45
            )
        end

        local priority =
            GetRoutingPriority()

        local view =
            WGRGetRosterView(
                priority
            )

        local differs =
            not WGRPriorityListsEqual(
                priority,
                view
            )

        setPriorityFromViewButton:SetEnabled(
            differs
        )

        setPriorityFromViewButton:SetAlpha(
            differs
            and 1.00
            or 0.45
        )
    end

    frame.UpdatePriorityTools =
        WGRUpdatePriorityTools

    setPriorityFromViewButton:SetScript(
        "OnClick",
        function()
            local priority =
                GetRoutingPriority()

            local view =
                WGRGetRosterView(
                    priority
                )

            if WGRPriorityListsEqual(
                priority,
                view
            )
            then
                return
            end

            StaticPopup_Show(
                "WGR_CONFIRM_SET_PRIORITY_FROM_VIEW",
                nil,
                nil,
                {
                    frame =
                        frame,
                    view =
                        WGRCopyList(
                            view
                        ),
                    updateViewDropdown =
                        WGRUpdateRosterViewDropdown,
                    updateDirectionDropdown =
                        WGRUpdateDirectionDropdown,
                }
            )
        end
    )

    setPriorityFromViewButton:SetScript(
        "OnEnter",
        function(self)
            GameTooltip:SetOwner(
                self,
                "ANCHOR_RIGHT"
            )

            GameTooltip:AddLine(
                "Set Priority From Current View",
                1.00,
                0.82,
                0.00
            )

            GameTooltip:AddLine(
                "Replaces routing priority with the order currently displayed in the roster. Your current priority is backed up first.",
                0.85,
                0.85,
                0.85,
                true
            )

            GameTooltip:Show()
        end
    )

    setPriorityFromViewButton:SetScript(
        "OnLeave",
        function()
            GameTooltip:Hide()
        end
    )

    restorePriorityButton:SetScript(
        "OnClick",
        function()
            if not WGRHasPriorityBackup() then
                return
            end

            StaticPopup_Show(
                "WGR_CONFIRM_RESTORE_PRIORITY",
                nil,
                nil,
                {
                    frame =
                        frame,
                }
            )
        end
    )

    restorePriorityButton:SetScript(
        "OnEnter",
        function(self)
            GameTooltip:SetOwner(
                self,
                "ANCHOR_RIGHT"
            )

            GameTooltip:AddLine(
                "Restore Previous Priority",
                1.00,
                0.82,
                0.00
            )

            if WGRHasPriorityBackup() then
                GameTooltip:AddLine(
                    WGRPriorityBackupDescription(),
                    0.85,
                    0.85,
                    0.85
                )

                GameTooltip:AddLine(
                    "Restoring swaps the current and previous orders, so you can restore again if needed.",
                    0.70,
                    0.70,
                    0.70,
                    true
                )
            else
                GameTooltip:AddLine(
                    "No priority backup is available yet.",
                    0.70,
                    0.70,
                    0.70
                )
            end

            GameTooltip:Show()
        end
    )

    restorePriorityButton:SetScript(
        "OnLeave",
        function()
            GameTooltip:Hide()
        end
    )

    WGRUpdatePriorityTools()

    local rosterColumns =
        CreateFrame(
            "Frame",
            nil,
            rosterPage
        )

    rosterColumns:SetSize(
        880,
        18
    )

    rosterColumns:SetPoint(
        "TOPLEFT",
        rosterPage,
        "TOPLEFT",
        0,
        -94
    )

    local function AddRosterHeader(
        text,
        x,
        width,
        justify
    )
        local label =
            rosterColumns:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormalSmall"
            )

        label:SetPoint(
            "LEFT",
            rosterColumns,
            "LEFT",
            x,
            0
        )

        label:SetWidth(
            width
        )

        label:SetJustifyH(
            justify or "LEFT"
        )

        label:SetText(
            text
        )

        return label
    end

    AddRosterHeader("#", 26, 24, "RIGHT")
    AddRosterHeader("Character", 54, 86, "LEFT")
    AddRosterHeader("Cls", 182, 36, "CENTER")
    AddRosterHeader("Spec", 222, 46, "CENTER")
    AddRosterHeader("Lvl", 272, 32, "CENTER")
    AddRosterHeader("iLvl", 308, 38, "CENTER")
    AddRosterHeader("Playtime", 350, 54, "CENTER")
    AddRosterHeader("Spec Mode", 408, 96, "CENTER")
    AddRosterHeader("Weapons", 510, 112, "CENTER")
    AddRosterHeader("Threshold", 628, 80, "CENTER")
    AddRosterHeader("Priority", 716, 74, "CENTER")
    AddRosterHeader("Status", 803, 76, "CENTER")

    local rosterScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            rosterPage,
            "UIPanelScrollFrameTemplate"
        )

    rosterScroll:SetPoint(
        "TOPLEFT",
        rosterColumns,
        "BOTTOMLEFT",
        0,
        -10
    )

    rosterScroll:SetPoint(
        "BOTTOMRIGHT",
        rosterPage,
        "BOTTOMRIGHT",
        -26,
        34
    )

    local rosterContent =
        CreateFrame(
            "Frame",
            nil,
            rosterScroll
        )

    rosterContent:SetSize(
        880,
        math.max(
            1,
            #GetRoutingPriority() * 26
        )
    )

    rosterScroll:SetScrollChild(
        rosterContent
    )

    frame.rosterContent =
        rosterContent

    frame.customSpecsPanel =
        CreateFrame(
            "Frame",
            nil,
            frame,
            "BackdropTemplate"
        )

    frame.customSpecsPanel:SetSize(
        250,
        170
    )

    frame.customSpecsPanel:SetBackdrop(
        {
            bgFile =
                "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile =
                "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 10,
            insets = {
                left = 4,
                right = 4,
                top = 4,
                bottom = 4,
            },
        }
    )

    frame.customSpecsPanel:SetBackdropColor(
        0.02,
        0.02,
        0.02,
        1.00
    )

    frame.customSpecsPanel.solidBackground =
        frame.customSpecsPanel:CreateTexture(
            nil,
            "BACKGROUND",
            nil,
            -8
        )

    frame.customSpecsPanel.solidBackground:SetPoint(
        "TOPLEFT",
        frame.customSpecsPanel,
        "TOPLEFT",
        5,
        -5
    )

    frame.customSpecsPanel.solidBackground:SetPoint(
        "BOTTOMRIGHT",
        frame.customSpecsPanel,
        "BOTTOMRIGHT",
        -5,
        5
    )

    frame.customSpecsPanel.solidBackground:SetColorTexture(
        0.015,
        0.015,
        0.015,
        1.00
    )

    frame.customSpecsPanel:SetFrameStrata(
        "FULLSCREEN_DIALOG"
    )
    frame.customSpecsPanel:SetFrameLevel(
        frame:GetFrameLevel() + 50
    )

    frame.customSpecsPanel:Hide()

    frame.customSpecsPanel.title =
        frame.customSpecsPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    frame.customSpecsPanel.title:SetPoint(
        "TOPLEFT",
        frame.customSpecsPanel,
        "TOPLEFT",
        12,
        -12
    )

    frame.customSpecsPanel.summary =
        frame.customSpecsPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    frame.customSpecsPanel.summary:SetPoint(
        "TOPLEFT",
        frame.customSpecsPanel,
        "TOPLEFT",
        12,
        -126
    )

    frame.customSpecsPanel.summary:SetWidth(
        205
    )

    frame.customSpecsPanel.summary:SetJustifyH(
        "LEFT"
    )

    frame.customSpecsPanel.summary:SetTextColor(
        0.72,
        0.72,
        0.72
    )

    frame.customSpecsPanel.done =
        CreateFrame(
            "Button",
            nil,
            frame.customSpecsPanel,
            "UIPanelButtonTemplate"
        )

    frame.customSpecsPanel.done:SetSize(
        70,
        22
    )

    frame.customSpecsPanel.done:SetPoint(
        "BOTTOMRIGHT",
        frame.customSpecsPanel,
        "BOTTOMRIGHT",
        -10,
        10
    )

    frame.customSpecsPanel.done:SetText(
        "Done"
    )

    frame.customSpecsPanel.done:SetScript(
        "OnClick",
        function()
            frame.customSpecsPanel:Hide()
        end
    )

    frame.customSpecsPanel.checks =
        {}

    frame.UpdateCustomSpecsPanel =
        function()
            local characterName =
                frame.customSpecsPanel.characterName

            if not characterName then
                return
            end

            local character =
                FindCharacterByName(
                    characterName
                )

            frame.customSpecsPanel.summary:SetText(
                "Using: "
                .. WGRCustomSpecsSummary(
                    characterName,
                    character
                )
            )

            for _, data
                in ipairs(
                    frame.customSpecsPanel.checks
                )
            do
                if data.check:IsShown()
                    and data.check.WGRSpecID
                then
                    local selected =
                        WGRGetCustomSpecs(
                            characterName
                        )

                    data.check:SetChecked(
                        selected
                        and selected[
                            tostring(
                                data.check.WGRSpecID
                            )
                        ]
                        == true
                        or false
                    )
                end
            end
        end

    frame.ShowCustomSpecsPanel =
        function(
            characterName,
            anchorButton
        )
            if not characterName
                or not anchorButton
            then
                return
            end

            frame.customSpecsPanel.characterName =
                characterName

            frame.customSpecsPanel:ClearAllPoints()

            local panelWidth =
                frame.customSpecsPanel:GetWidth()

            local anchorRight =
                anchorButton:GetRight()

            local screenWidth =
                UIParent:GetWidth()

            local rightEdge =
                anchorRight
                and (
                    anchorRight
                    + panelWidth
                    + 12
                )
                or 0

            if rightEdge
                > (
                    screenWidth
                    - 20
                )
            then
                frame.customSpecsPanel:SetPoint(
                    "TOPRIGHT",
                    anchorButton,
                    "TOPLEFT",
                    -8,
                    8
                )
            else
                frame.customSpecsPanel:SetPoint(
                    "TOPLEFT",
                    anchorButton,
                    "TOPRIGHT",
                    8,
                    8
                )
            end

            frame.customSpecsPanel.title:SetText(
                characterName
                .. " - Custom Specs"
            )

            for _, data
                in ipairs(
                    frame.customSpecsPanel.checks
                )
            do
                data.check:Hide()
                data.label:Hide()
            end

            local character =
                FindCharacterByName(
                    characterName
                )

            local classID =
                GetCharacterClassID(
                    characterName,
                    character
                )

            local specIDs =
                classID
                and WGRClassSpecIDs[
                    classID
                ]
                or {}

            for index, specID
                in ipairs(
                    specIDs
                )
            do
                local data =
                    frame.customSpecsPanel.checks[
                        index
                    ]

                if not data then
                    data = {}

                    data.check =
                        CreateFrame(
                            "CheckButton",
                            nil,
                            frame.customSpecsPanel,
                            "UICheckButtonTemplate"
                        )

                    data.label =
                        frame.customSpecsPanel:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlight"
                        )

                    data.label:SetPoint(
                        "LEFT",
                        data.check,
                        "RIGHT",
                        2,
                        0
                    )

                    data.check:SetScript(
                        "OnClick",
                        function(self)
                            WGRSetCustomSpecEnabled(
                                frame.customSpecsPanel.characterName,
                                self.WGRSpecID,
                                self:GetChecked()
                                    and true
                                    or false
                            )

                            frame.UpdateCustomSpecsPanel()
                            RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
                        end
                    )

                    frame.customSpecsPanel.checks[
                        index
                    ] =
                        data
                end

                data.check.WGRSpecID =
                    specID

                data.check:ClearAllPoints()

                data.check:SetPoint(
                    "TOPLEFT",
                    frame.customSpecsPanel,
                    "TOPLEFT",
                    10,
                    -34 - ((index - 1) * 28)
                )

                data.label:SetText(
                    WGRSpecNamesByID[
                        specID
                    ]
                    or tostring(
                        specID
                    )
                )

                data.check:Show()
                data.label:Show()
            end

            local summaryY =
                -42
                - (#specIDs * 28)

            frame.customSpecsPanel.summary:ClearAllPoints()
            frame.customSpecsPanel.summary:SetPoint(
                "TOPLEFT",
                frame.customSpecsPanel,
                "TOPLEFT",
                12,
                summaryY
            )

            frame.customSpecsPanel:SetHeight(
                102
                + (#specIDs * 28)
            )

            frame.UpdateCustomSpecsPanel()
            frame.customSpecsPanel:Show()
        end

    if not StaticPopupDialogs["WGR_CONFIRM_RESET_SPEC_WEAPON_BASELINE"] then
        StaticPopupDialogs["WGR_CONFIRM_RESET_SPEC_WEAPON_BASELINE"] = {
            text =
                "Reset %s weapon baseline?\n\nWBGR will erase its saved weapon data for this spec and rebuild it from your currently equipped weapons. If required components are missing, WBGR will try to inherit compatible weapon data from another recorded spec. Anything that cannot be recorded or inherited will be set to 0.",
            button1 = "Reset",
            button2 = "Cancel",
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnAccept = function(self, data)
                if not data then return end
                local ok, reason = WGRResetCurrentSpecWeaponBaseline(
                    data.characterName,
                    data.specID
                )

                if not ok then
                    if reason == "item_data_pending" then
                        print("|cffff5555WBGR:|r Weapon item data is still loading. Please try Reset again in a moment.")
                    elseif reason == "not_current_spec" then
                        print("|cffff5555WBGR:|r Switch to that specialization before resetting its weapon baseline.")
                    else
                        print("|cffff5555WBGR:|r Log into that character before resetting its weapon baseline.")
                    end
                    return
                end

                RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()

                if data.frame and data.frame.UpdateRoster then
                    data.frame.UpdateRoster()
                end

                if data.frame
                    and data.frame.ShowCustomWeaponsPanel
                    and data.frame.customWeaponsPanel
                    and data.frame.customWeaponsPanel.anchorButton
                then
                    data.frame.ShowCustomWeaponsPanel(
                        data.characterName,
                        data.frame.customWeaponsPanel.anchorButton
                    )
                end
            end,
        }
    end

    -- Custom weapon preferences panel
    frame.customWeaponsPanel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    frame.customWeaponsPanel:SetSize(640, 220)
    frame.customWeaponsPanel:SetBackdrop({bgFile="Interface\\DialogFrame\\UI-DialogBox-Background",edgeFile="Interface\\Tooltips\\UI-Tooltip-Border",tile=true,tileSize=16,edgeSize=10,insets={left=4,right=4,top=4,bottom=4}})
    frame.customWeaponsPanel:SetBackdropColor(0.02,0.02,0.02,1)
    frame.customWeaponsPanel:SetFrameStrata("FULLSCREEN_DIALOG")
    frame.customWeaponsPanel:SetFrameLevel(frame:GetFrameLevel()+50)
    frame.customWeaponsPanel:SetPropagateKeyboardInput(true)
    frame.customWeaponsPanel:SetScript("OnKeyDown", function(self, key)
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false)
            self:Hide()
        else
            self:SetPropagateKeyboardInput(true)
        end
    end)
    frame.customWeaponsPanel:Hide()
    frame.customWeaponsPanel.title=frame.customWeaponsPanel:CreateFontString(nil,"OVERLAY","GameFontNormal")
    frame.customWeaponsPanel.title:SetPoint("TOPLEFT",12,-12)
    frame.customWeaponsPanel.rows={}
    frame.customWeaponsPanel.done=CreateFrame("Button",nil,frame.customWeaponsPanel,"UIPanelButtonTemplate")
    frame.customWeaponsPanel.done:SetSize(70,22)
    frame.customWeaponsPanel.done:SetPoint("BOTTOMRIGHT",-10,10)
    frame.customWeaponsPanel.done:SetText("Done")
    frame.customWeaponsPanel.done:SetScript("OnClick",function() frame.customWeaponsPanel:Hide() end)

    frame.ShowCustomWeaponsPanel=function(characterName,anchorButton)
        local character=FindCharacterByName(characterName)
        local specIDs=WGRGetRoutingSpecIDs(characterName,character)
        frame.customWeaponsPanel.characterName=characterName
        frame.customWeaponsPanel.anchorButton=anchorButton
        frame.customWeaponsPanel:ClearAllPoints()
        frame.customWeaponsPanel:SetPoint("TOPRIGHT",anchorButton,"TOPLEFT",-8,8)
        frame.customWeaponsPanel.title:SetText(tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(characterName) or characterName).." - Custom Weapons")
        for _,r in ipairs(frame.customWeaponsPanel.rows) do r.frame:Hide() end
        for i,specID in ipairs(specIDs) do
            local r=frame.customWeaponsPanel.rows[i]
            if not r then
                r={}; r.frame=CreateFrame("Frame",nil,frame.customWeaponsPanel); r.frame:SetSize(610,72)
                r.name=r.frame:CreateFontString(nil,"OVERLAY","GameFontHighlight"); r.name:SetPoint("TOPLEFT",0,0); r.name:SetWidth(105); r.name:SetJustifyH("LEFT")
                r.drop=CreateWGRDropdown(r.frame,150,22); r.drop:SetPoint("TOPLEFT",108,4)
                r.eligible=r.frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall"); r.eligible:SetPoint("TOPLEFT",108,-20); r.eligible:SetWidth(170); r.eligible:SetJustifyH("LEFT"); r.eligible:SetTextColor(.7,.7,.7)
                r.override=r.frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall"); r.override:SetPoint("TOPLEFT",108,-38); r.override:SetWidth(170); r.override:SetJustifyH("LEFT"); r.override:SetTextColor(.95,.78,.15)
                r.baselineTitle=r.frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall"); r.baselineTitle:SetPoint("TOPLEFT",300,0); r.baselineTitle:SetWidth(200); r.baselineTitle:SetJustifyH("LEFT"); r.baselineTitle:SetText("Current Baseline:")
                r.baselineValue=r.frame:CreateFontString(nil,"OVERLAY","GameFontHighlight"); r.baselineValue:SetPoint("TOPLEFT",300,-18); r.baselineValue:SetWidth(220); r.baselineValue:SetJustifyH("LEFT")
                r.reset=CreateFrame("Button",nil,r.frame,"UIPanelButtonTemplate"); r.reset:SetSize(66,20); r.reset:SetPoint("TOPLEFT",300,-38); r.reset:SetText("Reset")
                frame.customWeaponsPanel.rows[i]=r
            end
            r.frame:ClearAllPoints(); r.frame:SetPoint("TOPLEFT",frame.customWeaponsPanel,"TOPLEFT",12,-38-((i-1)*76)); r.frame:Show()
            r.name:SetText(WGRSpecNamesByID[specID] or tostring(specID))
            local pref=WGRGetCustomWeaponPreference(characterName,specID)
            r.drop:SetValueText(pref=="ALL" and "All Eligible" or (WGRWeaponConfigLabels[pref] or pref))
            r.eligible:SetText("Eligible: "..WGRConfigListText(specID))

            local effectiveLevel, effectiveBaseline =
                WGRGetEffectiveSpecWeaponBaseline(
                    characterName,
                    character,
                    specID
                )

            local storedByCharacter = nil
            if WarboundGearRouterDB.specWeaponBaselines then
                if WGRDataGetCharacterMapValue then
                    storedByCharacter = WGRDataGetCharacterMapValue(
                        WarboundGearRouterDB.specWeaponBaselines,
                        characterName,
                        true
                    )
                else
                    storedByCharacter = WarboundGearRouterDB.specWeaponBaselines[
                        string.lower(characterName or "")
                    ]
                end
            end
            local storedBaseline = storedByCharacter
                and storedByCharacter[tostring(specID)]
                or nil

            local displayConfig =
                effectiveBaseline and effectiveBaseline.weaponConfig
                or storedBaseline and storedBaseline.weaponConfig
                or nil

            local configText =
                displayConfig
                and (WGRWeaponConfigLabels[displayConfig] or tostring(displayConfig))
                or "Not initialized"

            local inherited =
                (effectiveBaseline and effectiveBaseline.inherited == true)
                or (storedBaseline and storedBaseline.resetInherited == true)

            local incomplete =
                not effectiveLevel
                or effectiveLevel <= 0
                or (storedBaseline and storedBaseline.weaponConfigState == "PARTIAL")

            local warning = inherited or incomplete
            local levelText = tostring(math.floor((tonumber(effectiveLevel) or 0) + 0.5))
            r.baselineValue:SetText(
                levelText
                .. (warning and " |TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:14:14:0:0|t" or "")
                .. " ("
                .. configText
                .. ")"
            )

            r.baselineValue:EnableMouse(true)
            r.baselineValue:SetScript("OnEnter", function(self)
                if not warning then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if incomplete then
                    GameTooltip:SetText("Incomplete or uninitialized baseline", 1, .82, 0)
                    if storedBaseline and storedBaseline.weaponConfigState == "PARTIAL" then
                        GameTooltip:AddLine("WBGR has only part of this weapon setup recorded. Missing components are treated as 0 until the setup can be completed or inherited.", 1, 1, 1, true)
                    else
                        GameTooltip:AddLine("WBGR does not have a complete weapon baseline recorded for this spec.", 1, 1, 1, true)
                    end
                else
                    GameTooltip:SetText("Inherited baseline", 1, .82, 0)
                end
                if inherited then
                    local source =
                        (effectiveBaseline and effectiveBaseline.inheritedFromSpecName)
                        or (storedBaseline and storedBaseline.inheritedFromSpecName)
                        or "another spec"
                    GameTooltip:AddLine("This baseline uses compatible weapon data inherited from "..tostring(source)..".", 1, 1, 1, true)
                end
                GameTooltip:Show()
            end)
            r.baselineValue:SetScript("OnLeave", function() GameTooltip:Hide() end)

            local currentSpec = GetCurrentSpecInfo()
            local canReset =
                WGRDataIsCurrentCharacter
                and WGRDataIsCurrentCharacter(characterName)
                and currentSpec
                and tonumber(currentSpec.id) == tonumber(specID)

            r.reset:SetEnabled(canReset and true or false)
            r.reset:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if canReset then
                    GameTooltip:SetText("Reset weapon baseline", 1, .82, 0)
                    GameTooltip:AddLine("Erase this spec's saved weapon baseline and rebuild it from the gear currently equipped for this spec. Missing components may be inherited; anything still missing becomes 0.", 1, 1, 1, true)
                else
                    GameTooltip:SetText("Reset unavailable", 1, .82, 0)
                    GameTooltip:AddLine("Log into this character and switch to this specialization before resetting its weapon baseline.", 1, 1, 1, true)
                end
                GameTooltip:Show()
            end)
            r.reset:SetScript("OnLeave", function() GameTooltip:Hide() end)

            local rowSpecID = specID
            r.reset:SetScript("OnClick", function()
                StaticPopup_Show(
                    "WGR_CONFIRM_RESET_SPEC_WEAPON_BASELINE",
                    WGRSpecNamesByID[rowSpecID] or tostring(rowSpecID),
                    nil,
                    {
                        frame = frame,
                        characterName = characterName,
                        specID = rowSpecID,
                    }
                )
            end)

            local overrideText=""
            local classID=GetCharacterClassID(characterName,character)

            if WGRCustomSelectionOverridesGlobal(characterName,specID) then
                if specID==72 then
                    if pref=="DUAL_1H" then
                        overrideText="Allows Dual 1H despite the global Dual 2H preference."
                    else
                        overrideText="Allows Dual 1H and Dual 2H despite the global Dual 2H preference."
                    end
                elseif specID==577 or specID==581 or specID==1480 then
                    overrideText=(specID == 1480 and "Allows generic 1H Intellect weapons despite the global Warglaive preference." or "Allows generic 1H Agility weapons despite the global Warglaive preference.")
                end
            end

            r.override:SetText(overrideText)
            r.drop:SetScript("OnClick",function(self)
                MenuUtil.CreateContextMenu(self,function(owner,root)
                    root:CreateTitle((WGRSpecNamesByID[specID] or tostring(specID)).." Weapons")
                    local choices={{"ALL","All Eligible"}}
                    for _,cfg in ipairs(WGRSpecEligibleWeaponConfigs[specID] or {}) do choices[#choices+1]={cfg,WGRWeaponConfigLabels[cfg] or cfg} end
                    for _,choice in ipairs(choices) do local value,label=choice[1],choice[2]
                        root:CreateRadio(label,function() return WGRGetCustomWeaponPreference(characterName,specID)==value end,function()
                            WGRSetCustomWeaponPreference(characterName,specID,value)
                            self:SetValueText(value=="ALL" and "All Eligible" or (WGRWeaponConfigLabels[value] or value))
                            frame.UpdateRoster(); RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
                            if frame.UpdateGlobalWeaponOverrideHelp then frame.UpdateGlobalWeaponOverrideHelp() end

                            local updatedPref=WGRGetCustomWeaponPreference(characterName,specID)
                            r.eligible:SetText("Eligible: "..WGRConfigListText(specID))

                            local updatedOverride=""
                            local updatedClassID=GetCharacterClassID(characterName,character)

                            if WGRCustomSelectionOverridesGlobal(characterName,specID) then
                                if specID==72 then
                                    if updatedPref=="DUAL_1H" then
                                        updatedOverride="Allows Dual 1H despite the global Dual 2H preference."
                                    else
                                        updatedOverride="Allows Dual 1H and Dual 2H despite the global Dual 2H preference."
                                    end
                                elseif specID==577 or specID==581 or specID==1480 then
                                    updatedOverride=(specID == 1480 and "Allows generic 1H Intellect weapons despite the global Warglaive preference." or "Allows generic 1H Agility weapons despite the global Warglaive preference.")
                                end
                            end

                            r.override:SetText(updatedOverride)
                        end)
                    end
                end)
            end)
        end
        frame.customWeaponsPanel:SetHeight(76+(#specIDs*76))
        frame.customWeaponsPanel:SetPropagateKeyboardInput(true)
        frame.customWeaponsPanel:Show()
    end

    -- Custom threshold editor
    -- Small WGR-owned panel anchored beside the dropdown that launched it.
    frame.customThresholdPanel =
        CreateFrame(
            "Frame",
            nil,
            frame,
            "BackdropTemplate"
        )

    frame.customThresholdPanel:SetSize(
        285,
        118
    )

    frame.customThresholdPanel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 16,
        edgeSize = 10,
        insets = {
            left = 4,
            right = 4,
            top = 4,
            bottom = 4,
        },
    })

    frame.customThresholdPanel:SetBackdropColor(
        0.02,
        0.02,
        0.02,
        1.00
    )

    frame.customThresholdPanel:SetFrameStrata(
        "FULLSCREEN_DIALOG"
    )

    frame.customThresholdPanel:SetFrameLevel(
        frame:GetFrameLevel() + 50
    )

    frame.customThresholdPanel:SetPropagateKeyboardInput(
        true
    )

    frame.customThresholdPanel:Hide()

    frame.customThresholdPanel.title =
        frame.customThresholdPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    frame.customThresholdPanel.title:SetPoint(
        "TOPLEFT",
        frame.customThresholdPanel,
        "TOPLEFT",
        12,
        -12
    )

    frame.customThresholdPanel.label =
        frame.customThresholdPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    frame.customThresholdPanel.label:SetPoint(
        "TOPLEFT",
        frame.customThresholdPanel,
        "TOPLEFT",
        12,
        -43
    )

    frame.customThresholdPanel.label:SetText(
        "iLvl threshold:"
    )

    frame.customThresholdPanel.editBox =
        CreateFrame(
            "EditBox",
            nil,
            frame.customThresholdPanel,
            "InputBoxTemplate"
        )

    frame.customThresholdPanel.editBox:SetSize(
        70,
        22
    )

    frame.customThresholdPanel.editBox:SetPoint(
        "LEFT",
        frame.customThresholdPanel.label,
        "RIGHT",
        10,
        0
    )

    frame.customThresholdPanel.editBox:SetAutoFocus(
        false
    )

    frame.customThresholdPanel.editBox:SetNumeric(
        true
    )

    frame.customThresholdPanel.editBox:SetMaxLetters(
        3
    )

    frame.customThresholdPanel.setButton =
        CreateFrame(
            "Button",
            nil,
            frame.customThresholdPanel,
            "UIPanelButtonTemplate"
        )

    frame.customThresholdPanel.setButton:SetSize(
        90,
        22
    )

    frame.customThresholdPanel.setButton:SetPoint(
        "BOTTOMRIGHT",
        frame.customThresholdPanel,
        "BOTTOMRIGHT",
        -82,
        10
    )

    frame.customThresholdPanel.setButton:SetText(
        "Set"
    )

    frame.customThresholdPanel.cancelButton =
        CreateFrame(
            "Button",
            nil,
            frame.customThresholdPanel,
            "UIPanelButtonTemplate"
        )

    frame.customThresholdPanel.cancelButton:SetSize(
        70,
        22
    )

    frame.customThresholdPanel.cancelButton:SetPoint(
        "LEFT",
        frame.customThresholdPanel.setButton,
        "RIGHT",
        6,
        0
    )

    frame.customThresholdPanel.cancelButton:SetText(
        "Cancel"
    )

    frame.WGRHideCustomThresholdPanel = function()
        frame.customThresholdPanel:Hide()
        frame.customThresholdPanel.editBox:ClearFocus()
    end

    frame.WGRAcceptCustomThreshold = function()
        local panel =
            frame.customThresholdPanel

        local value =
            tonumber(
                panel.editBox:GetText()
            )

        if value == nil then
            print(
                "|cffff5555WBGR:|r Threshold must be a number."
            )
            return
        end

        value =
            math.max(
                0,
                math.floor(
                    value + 0.5
                )
            )

        if panel.characterName then
            WGRSetCharacterThreshold(
                panel.characterName,
                value
            )

            if frame.UpdateRoster then
                frame.UpdateRoster()
            end
        else
            WGRSetGlobalUpgradeThreshold(
                value
            )

            if panel.updateDropdown then
                panel.updateDropdown()
            end

            if frame.UpdateRoster then
                frame.UpdateRoster()
            end
        end

        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
        frame.WGRHideCustomThresholdPanel()
    end

    frame.customThresholdPanel.setButton:SetScript(
        "OnClick",
        frame.WGRAcceptCustomThreshold
    )

    frame.customThresholdPanel.cancelButton:SetScript(
        "OnClick",
        frame.WGRHideCustomThresholdPanel
    )

    frame.customThresholdPanel.editBox:SetScript(
        "OnEnterPressed",
        frame.WGRAcceptCustomThreshold
    )

    frame.customThresholdPanel.editBox:SetScript(
        "OnEscapePressed",
        frame.WGRHideCustomThresholdPanel
    )

    frame.customThresholdPanel:SetScript(
        "OnKeyDown",
        function(self, key)
            if key == "ESCAPE" then
                self:SetPropagateKeyboardInput(false)
                frame.WGRHideCustomThresholdPanel()
            else
                self:SetPropagateKeyboardInput(true)
            end
        end
    )

    frame.ShowCustomThresholdPanel =
        function(
            characterName,
            anchorButton,
            updateDropdown
        )
            if not anchorButton then
                return
            end

            local panel =
                frame.customThresholdPanel

            panel.characterName =
                characterName

            panel.updateDropdown =
                updateDropdown

            if characterName then
                panel.title:SetText(
                    characterName
                    .. " - Custom Threshold"
                )

                panel.editBox:SetText(
                    tostring(
                        WGRGetCharacterThresholdOverride(
                            characterName
                        )
                        or WGRGetGlobalUpgradeThreshold()
                    )
                )
            else
                panel.title:SetText(
                    "Default - Custom Threshold"
                )

                panel.editBox:SetText(
                    tostring(
                        WGRGetGlobalUpgradeThreshold()
                    )
                )
            end

            panel:ClearAllPoints()

            local panelWidth =
                panel:GetWidth()

            local anchorRight =
                anchorButton:GetRight()

            local screenWidth =
                UIParent:GetWidth()

            if anchorRight
                and screenWidth
                and (
                    anchorRight
                    + panelWidth
                    + 12
                ) <= screenWidth
            then
                panel:SetPoint(
                    "TOPLEFT",
                    anchorButton,
                    "TOPRIGHT",
                    8,
                    6
                )
            else
                panel:SetPoint(
                    "TOPRIGHT",
                    anchorButton,
                    "TOPLEFT",
                    -8,
                    6
                )
            end

            panel:SetPropagateKeyboardInput(
                true
            )

            panel:Show()
            panel.editBox:SetFocus()
            panel.editBox:HighlightText()
        end

    frame.rosterRows = {}

    local insertionPreview =
        rosterContent:CreateTexture(
            nil,
            "OVERLAY"
        )

    insertionPreview:SetColorTexture(
        1.00,
        0.82,
        0.00,
        1.00
    )

    insertionPreview:SetHeight(
        3
    )

    insertionPreview:Hide()

    frame.insertionPreview =
        insertionPreview

    local function WGRUpdateInsertionPreview()
        if not frame.WGRDraggedCharacter then
            insertionPreview:Hide()
            return
        end

        local priority =
            GetRoutingPriority()

        local slot =
            WGRGetRosterInsertSlot(
                rosterContent,
                #priority
            )

        if not slot then
            insertionPreview:Hide()
            return
        end

        frame.WGRCurrentInsertSlot =
            slot

        local yOffset =
            -((slot - 1) * 34)

        insertionPreview:ClearAllPoints()

        insertionPreview:SetPoint(
            "TOPLEFT",
            rosterContent,
            "TOPLEFT",
            24,
            yOffset
        )

        insertionPreview:SetPoint(
            "TOPRIGHT",
            rosterContent,
            "TOPRIGHT",
            -4,
            yOffset
        )

        insertionPreview:Show()
    end

    local function WGRAutoScrollRosterWhileDragging(
        elapsed
    )
        if not frame.WGRDraggedCharacter
            or not rosterScroll
        then
            return
        end

        local scale =
            rosterScroll:GetEffectiveScale()
            or 1

        local _, cursorY =
            GetCursorPosition()

        cursorY =
            cursorY / scale

        local top =
            rosterScroll:GetTop()

        local bottom =
            rosterScroll:GetBottom()

        if not top
            or not bottom
        then
            return
        end

        local edgeZone = 42
        local direction = 0
        local strength = 0

        if cursorY > top - edgeZone
            and cursorY <= top + 8
        then
            direction = -1
            strength =
                math.min(
                    1,
                    math.max(
                        0,
                        (
                            cursorY
                            - (top - edgeZone)
                        ) / edgeZone
                    )
                )
        elseif cursorY < bottom + edgeZone
            and cursorY >= bottom - 8
        then
            direction = 1
            strength =
                math.min(
                    1,
                    math.max(
                        0,
                        (
                            (bottom + edgeZone)
                            - cursorY
                        ) / edgeZone
                    )
                )
        end

        if direction == 0
            or strength <= 0
        then
            return
        end

        local current =
            rosterScroll:GetVerticalScroll()
            or 0

        local maximum =
            rosterScroll:GetVerticalScrollRange()
            or 0

        if maximum <= 0 then
            return
        end

        -- Slow near the inner edge, faster as the cursor pushes farther
        -- toward the top/bottom boundary.
        local pixelsPerSecond =
            85
            + (235 * strength)

        local nextScroll =
            current
            + (
                direction
                * pixelsPerSecond
                * (elapsed or 0)
            )

        nextScroll =
            math.max(
                0,
                math.min(
                    maximum,
                    nextScroll
                )
            )

        if math.abs(nextScroll - current)
            >= 0.25
        then
            rosterScroll:SetVerticalScroll(
                nextScroll
            )
        end
    end

    local dragPreviewFrame =
        CreateFrame(
            "Frame",
            nil,
            rosterPage
        )

    dragPreviewFrame:SetScript(
        "OnUpdate",
        function(self, elapsed)
            WGRAutoScrollRosterWhileDragging(
                elapsed
            )

            WGRUpdateInsertionPreview()
        end
    )

    frame.dragPreviewFrame =
        dragPreviewFrame

    local restoreRemovedButton =
        CreateFrame(
            "Button",
            nil,
            rosterPage,
            "UIPanelButtonTemplate"
        )

    restoreRemovedButton:SetSize(
        190,
        24
    )

    restoreRemovedButton:SetPoint(
        "BOTTOMLEFT",
        rosterPage,
        "BOTTOMLEFT",
        0,
        0
    )

    restoreRemovedButton:SetText(
        "Restore Removed Characters"
    )

    restoreRemovedButton:Hide()

    frame.restoreRemovedButton =
        restoreRemovedButton

    local removedPanel =
        CreateFrame(
            "Frame",
            nil,
            rosterPage,
            "BackdropTemplate"
        )

    removedPanel:SetPoint(
        "TOPLEFT",
        rosterPage,
        "TOPLEFT",
        18,
        -18
    )

    removedPanel:SetPoint(
        "BOTTOMRIGHT",
        rosterPage,
        "BOTTOMRIGHT",
        -18,
        18
    )

    removedPanel:SetBackdrop({
        bgFile =
            "Interface\\Buttons\\WHITE8X8",
        edgeFile =
            "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 16,
        edgeSize = 12,
        insets = {
            left = 4,
            right = 4,
            top = 4,
            bottom = 4,
        },
    })

    removedPanel:SetBackdropColor(
        0.04,
        0.04,
        0.04,
        0.98
    )

    removedPanel:SetFrameLevel(
        rosterPage:GetFrameLevel() + 20
    )

    removedPanel:Hide()

    frame.removedPanel =
        removedPanel

    local removedTitle =
        removedPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    removedTitle:SetPoint(
        "TOPLEFT",
        removedPanel,
        "TOPLEFT",
        14,
        -14
    )

    removedTitle:SetText(
        "Removed Characters"
    )

    local removedHelp =
        removedPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    removedHelp:SetPoint(
        "TOPLEFT",
        removedTitle,
        "BOTTOMLEFT",
        0,
        -6
    )

    removedHelp:SetTextColor(
        0.70,
        0.70,
        0.70
    )

    removedHelp:SetText(
        "Removed characters stay excluded from routing and automatic discovery until restored."
    )

    local removedClose =
        CreateFrame(
            "Button",
            nil,
            removedPanel,
            "UIPanelButtonTemplate"
        )

    removedClose:SetSize(
        76,
        23
    )

    removedClose:SetPoint(
        "TOPRIGHT",
        removedPanel,
        "TOPRIGHT",
        -12,
        -12
    )

    removedClose:SetText(
        "Close"
    )

    removedClose:SetScript(
        "OnClick",
        function()
            removedPanel:Hide()
        end
    )

    local removedScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            removedPanel,
            "UIPanelScrollFrameTemplate"
        )

    removedScroll:SetPoint(
        "TOPLEFT",
        removedHelp,
        "BOTTOMLEFT",
        0,
        -14
    )

    removedScroll:SetPoint(
        "BOTTOMRIGHT",
        removedPanel,
        "BOTTOMRIGHT",
        -30,
        14
    )

    local removedContent =
        CreateFrame(
            "Frame",
            nil,
            removedScroll
        )

    removedContent:SetSize(
        560,
        1
    )

    removedScroll:SetScrollChild(
        removedContent
    )

    frame.removedRows = {}

    frame.UpdateRemovedCharacters =
        function()
            local removed =
                WGRGetRemovedCharacters()

            restoreRemovedButton:SetShown(
                #removed > 0
            )

            for _, row
                in ipairs(
                    frame.removedRows
                )
            do
                row:Hide()
            end

            removedContent:SetHeight(
                math.max(
                    1,
                    #removed * 34
                )
            )

            for index, record
                in ipairs(
                    removed
                )
            do
                local row =
                    frame.removedRows[
                        index
                    ]

                if not row then
                    row =
                        CreateFrame(
                            "Frame",
                            nil,
                            removedContent
                        )

                    row:SetSize(
                        560,
                        30
                    )

                    local nameText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlight"
                        )

                    nameText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        2,
                        0
                    )

                    nameText:SetWidth(
                        300
                    )

                    nameText:SetJustifyH(
                        "LEFT"
                    )

                    row.nameText =
                        nameText

                    local restore =
                        CreateFrame(
                            "Button",
                            nil,
                            row,
                            "UIPanelButtonTemplate"
                        )

                    restore:SetSize(
                        90,
                        23
                    )

                    restore:SetPoint(
                        "RIGHT",
                        row,
                        "RIGHT",
                        -4,
                        0
                    )

                    restore:SetText(
                        "Restore"
                    )

                    row.restore =
                        restore

                    frame.removedRows[
                        index
                    ] =
                        row
                end

                row:ClearAllPoints()

                row:SetPoint(
                    "TOPLEFT",
                    removedContent,
                    "TOPLEFT",
                    0,
                    -((index - 1) * 34)
                )

                row.nameText:SetText(
                    WGRDataFormatCharacterDisplayName
                    and WGRDataFormatCharacterDisplayName(
                        record.name
                    )
                    or record.name
                )

                local restoreName =
                    record.name
                local restoreStateKey =
                    record._stateKey

                row.restore:SetScript(
                    "OnClick",
                    function()
                        if WGRRestoreRemovedCharacter(
                            restoreName,
                            restoreStateKey
                        )
                        then
                            frame.UpdateRemovedCharacters()
                            frame.UpdateRoster()
                            WGRMailUpdateTrackerFrame()

                            print(
                                "|cff00ff00WBGR:|r "
                                .. tostring(WGRDataFormatCharacterDisplayName and WGRDataFormatCharacterDisplayName(restoreName) or restoreName)
                                .. " restored to the WBGR roster."
                            )
                        end
                    end
                )

                row:Show()
            end

            if #removed == 0 then
                removedPanel:Hide()
            end
        end

    restoreRemovedButton:SetScript(
        "OnClick",
        function()
            frame.UpdateRemovedCharacters()
            removedPanel:Show()
        end
    )

    if not WGRHasPriorityBackup()
        and WarboundGearRouterDB.priorityBackup == false
    then
        WGRSavePriorityBackup(
            "Safety snapshot before priority-management changes"
        )
    end

    if frame.UpdatePriorityTools then
        frame.UpdatePriorityTools()
    end

    frame.warbandRosterRow =
        CreateFrame(
            "Frame",
            nil,
            rosterContent
        )

    frame.warbandRosterRow:SetSize(880, 32)

    frame.warbandRosterRow.bg =
        frame.warbandRosterRow:CreateTexture(
            nil,
            "BACKGROUND"
        )
    frame.warbandRosterRow.bg:SetAllPoints()
    frame.warbandRosterRow.bg:SetColorTexture(
        0.08, 0.14, 0.20, 0.55
    )

    frame.warbandRosterRow.nameText =
        frame.warbandRosterRow:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )
    frame.warbandRosterRow.nameText:SetPoint(
        "LEFT",
        frame.warbandRosterRow,
        "LEFT",
        54,
        0
    )
    frame.warbandRosterRow.nameText:SetText("Warband Bank")
    frame.warbandRosterRow.nameText:SetTextColor(
        0.35, 0.80, 1.00
    )

    frame.warbandRosterRow.heldGearButton =
        CreateFrame(
            "Button",
            nil,
            frame.warbandRosterRow
        )
    frame.warbandRosterRow.heldGearButton:SetSize(20, 20)
    frame.warbandRosterRow.heldGearButton:SetPoint(
        "LEFT",
        frame.warbandRosterRow,
        "LEFT",
        158,
        0
    )
    frame.warbandRosterRow.heldGearButton.icon =
        frame.warbandRosterRow.heldGearButton:CreateTexture(
            nil,
            "ARTWORK"
        )
    frame.warbandRosterRow.heldGearButton.icon:SetAllPoints()
    frame.warbandRosterRow.heldGearButton.icon:SetTexture(
        "Interface\\Buttons\\Button-Backpack-Up"
    )
    frame.warbandRosterRow.heldGearButton.count =
        frame.warbandRosterRow.heldGearButton:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )
    frame.warbandRosterRow.heldGearButton.count:SetPoint(
        "BOTTOMRIGHT",
        frame.warbandRosterRow.heldGearButton,
        "BOTTOMRIGHT",
        2,
        -1
    )
    frame.warbandRosterRow.heldGearButton.count:SetTextColor(
        1.00, 0.82, 0.00
    )
    frame.warbandRosterRow.heldGearButton.count:SetShadowColor(
        0.00, 0.00, 0.00, 1.00
    )
    frame.warbandRosterRow.heldGearButton.count:SetShadowOffset(1, -1)
    frame.warbandRosterRow.heldGearButton:SetScript(
        "OnEnter",
        function(self)
            WGRShowHeldGearTooltip(
                self,
                "Warband Bank",
                WGRRosterWarbandHeldGearSummary()
            )
        end
    )
    frame.warbandRosterRow.heldGearButton:SetScript(
        "OnLeave",
        function()
            GameTooltip:Hide()
        end
    )
    frame.warbandRosterRow.heldGearButton:RegisterForClicks(
        "LeftButtonUp",
        "RightButtonUp"
    )
    frame.warbandRosterRow.heldGearButton:SetScript(
        "OnClick",
        function()
            GameTooltip:Hide()
            WGRShowMainTab("GEAR_FINDER")

            if frame.ShowGearSearchForLocation then
                frame.ShowGearSearchForLocation("WBK")
            end
        end
    )

    frame.UpdateRoster =
        function()
            local priority =
                GetRoutingPriority()

            local view =
                WGRGetRosterView(
                    priority
                )

            local priorityIndex =
                WGRRosterPriorityIndex(
                    priority
                )

            frame.WGRWarbandHeldSummary =
                WGRRosterWarbandHeldGearSummary()
            frame.WGRWarbandHeldCount =
                frame.WGRWarbandHeldSummary
                and tonumber(
                    frame.WGRWarbandHeldSummary.total
                )
                or 0

            frame.WGRWarbandRosterPosition =
                #view + 1

            if (
                WarboundGearRouterDB.interface.rosterViewSort
                or "PRIORITY"
            ) == "HOLDERS"
                and frame.WGRWarbandHeldCount > 0
            then
                frame.WGRWarbandRosterPosition =
                    1

                frame.WGRHolderScanIndex =
                    1

                while frame.WGRHolderScanIndex
                    <= #view
                do
                    frame.WGRHolderScanSummary =
                        WGRRosterHeldGearSummary(
                            view[
                                frame.WGRHolderScanIndex
                            ]
                        )

                    if frame.WGRHolderScanSummary
                        and (
                            tonumber(
                                frame.WGRHolderScanSummary.total
                            )
                            or 0
                        ) > 0
                    then
                        frame.WGRWarbandRosterPosition =
                            frame.WGRWarbandRosterPosition
                            + 1

                        frame.WGRHolderScanIndex =
                            frame.WGRHolderScanIndex
                            + 1
                    else
                        break
                    end
                end

                frame.WGRHolderScanIndex =
                    nil
                frame.WGRHolderScanSummary =
                    nil
            end

            rosterContent:SetHeight(
                math.max(
                    1,
                    (#view + 1) * 34
                )
            )

            if frame.rosterCount then
                frame.rosterCount:SetText(
                    tostring(#priority)
                        .. " characters"
                )
            end

            if frame.UpdateRemovedCharacters then
                frame.UpdateRemovedCharacters()
            end

            if frame.UpdatePriorityTools then
                frame.UpdatePriorityTools()
            end

            -- Hide old rows first. They will be reused below.
            for _, oldRow
                in ipairs(
                    frame.rosterRows
                )
            do
                oldRow:Hide()
            end

            for index, characterName
                in ipairs(
                    view
                )
            do
                local row =
                    frame.rosterRows[
                        index
                    ]

                if not row then
                    row =
                        CreateFrame(
                            "Frame",
                            nil,
                            rosterContent
                        )

                    row:SetSize(
                        880,
                        32
                    )

                    local dragHighlight =
                        row:CreateTexture(
                            nil,
                            "BACKGROUND",
                            nil,
                            1
                        )

                    dragHighlight:SetAllPoints(
                        row
                    )

                    dragHighlight:SetColorTexture(
                        0.20,
                        0.70,
                        1.00,
                        0.22
                    )

                    dragHighlight:Hide()

                    row.dragHighlight =
                        dragHighlight

                    local highlight =
                        row:CreateTexture(
                            nil,
                            "BACKGROUND"
                        )

                    highlight:SetAllPoints(
                        row
                    )

                    highlight:SetColorTexture(
                        1.00,
                        0.82,
                        0.00,
                        0.12
                    )

                    highlight:Hide()

                    row.highlight =
                        highlight

                    local dragHandle =
                        CreateFrame(
                            "Button",
                            nil,
                            row
                        )

                    dragHandle:SetSize(
                        24,
                        24
                    )

                    dragHandle:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        0,
                        0
                    )

                    dragHandle:RegisterForDrag(
                        "LeftButton"
                    )

                    local gripBars = {}

                    for barIndex = 1, 3 do
                        local bar =
                            dragHandle:CreateTexture(
                                nil,
                                "ARTWORK"
                            )

                        bar:SetColorTexture(
                            0.78,
                            0.78,
                            0.78,
                            0.95
                        )

                        bar:SetSize(
                            12,
                            2
                        )

                        bar:SetPoint(
                            "CENTER",
                            dragHandle,
                            "CENTER",
                            0,
                            (2 - barIndex) * 4
                        )

                        gripBars[
                            barIndex
                        ] =
                            bar
                    end

                    dragHandle.gripBars =
                        gripBars

                    row.dragHandle =
                        dragHandle

                    local priorityText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    priorityText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        26,
                        0
                    )

                    priorityText:SetWidth(
                        24
                    )

                    priorityText:SetJustifyH(
                        "RIGHT"
                    )

                    row.priorityText =
                        priorityText

                    local nameText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlight"
                        )

                    nameText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        54,
                        0
                    )

                    nameText:SetWidth(
                        100
                    )

                    nameText:SetJustifyH(
                        "LEFT"
                    )

                    row.nameText =
                        nameText

                    row.heldGearButton =
                        CreateFrame(
                            "Button",
                            nil,
                            row
                        )

                    row.heldGearButton:SetSize(
                        20,
                        20
                    )

                    row.heldGearButton:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        158,
                        0
                    )

                    row.heldGearButton.icon =
                        row.heldGearButton:CreateTexture(
                            nil,
                            "ARTWORK"
                        )

                    row.heldGearButton.icon:SetAllPoints(
                        row.heldGearButton
                    )

                    row.heldGearButton.icon:SetTexture(
                        "Interface\\Buttons\\Button-Backpack-Up"
                    )

                    row.heldGearButton.count =
                        row.heldGearButton:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    row.heldGearButton.count:SetPoint(
                        "BOTTOMRIGHT",
                        row.heldGearButton,
                        "BOTTOMRIGHT",
                        2,
                        -1
                    )

                    row.heldGearButton.count:SetTextColor(
                        1.00,
                        0.82,
                        0.00
                    )

                    row.heldGearButton.count:SetShadowColor(
                        0.00,
                        0.00,
                        0.00,
                        1.00
                    )

                    row.heldGearButton.count:SetShadowOffset(
                        1,
                        -1
                    )

                    row.heldGearButton:RegisterForClicks(
                        "LeftButtonUp",
                        "RightButtonUp"
                    )

                    row.heldGearButton:Hide()

                    local classText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    classText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        182,
                        0
                    )

                    classText:SetWidth(
                        36
                    )

                    classText:SetJustifyH(
                        "CENTER"
                    )

                    row.classText =
                        classText

                    local specText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    specText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        222,
                        0
                    )

                    specText:SetWidth(
                        46
                    )

                    specText:SetJustifyH(
                        "CENTER"
                    )

                    row.specText =
                        specText

                    local levelText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    levelText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        272,
                        0
                    )

                    levelText:SetWidth(
                        32
                    )

                    levelText:SetJustifyH(
                        "CENTER"
                    )

                    row.levelText =
                        levelText

                    local itemLevelText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    itemLevelText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        308,
                        0
                    )

                    itemLevelText:SetWidth(
                        38
                    )

                    itemLevelText:SetJustifyH(
                        "CENTER"
                    )

                    row.itemLevelText =
                        itemLevelText

                    local playtimeText =
                        row:CreateFontString(
                            nil,
                            "OVERLAY",
                            "GameFontHighlightSmall"
                        )

                    playtimeText:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        350,
                        0
                    )

                    playtimeText:SetWidth(
                        54
                    )

                    playtimeText:SetJustifyH(
                        "CENTER"
                    )

                    row.playtimeText =
                        playtimeText

                    local specModeButton =
                        CreateWGRDropdown(
                            row,
                            96,
                            22
                        )

                    specModeButton:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        408,
                        0
                    )

                    row.specModeButton =
                        specModeButton

                    local weaponModeButton =
                        CreateWGRDropdown(
                            row,
                            112,
                            22
                        )

                    weaponModeButton:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        510,
                        0
                    )

                    row.weaponModeButton =
                        weaponModeButton

                    local thresholdDropdown =
                        CreateWGRDropdown(
                            row,
                            80,
                            22
                        )

                    thresholdDropdown:SetPoint(
                        "LEFT",
                        row,
                        "LEFT",
                        628,
                        0
                    )

                    row.thresholdDropdown =
                        thresholdDropdown

                    -- Large, font-independent priority controls.
                    local upButton =
                        CreateFrame(
                            "Button",
                            nil,
                            row
                        )

                    upButton:SetSize(
                        30,
                        30
                    )

                    upButton:SetPoint(
                        "RIGHT",
                        row,
                        "RIGHT",
                        -122,
                        0
                    )

                    upButton:SetNormalTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Up"
                    )

                    upButton:SetPushedTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Down"
                    )

                    upButton:SetDisabledTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Disabled"
                    )

                    row.upButton =
                        upButton

                    local downButton =
                        CreateFrame(
                            "Button",
                            nil,
                            row
                        )

                    downButton:SetSize(
                        30,
                        30
                    )

                    downButton:SetPoint(
                        "RIGHT",
                        row,
                        "RIGHT",
                        -88,
                        0
                    )

                    downButton:SetNormalTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up"
                    )

                    downButton:SetPushedTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Down"
                    )

                    downButton:SetDisabledTexture(
                        "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Disabled"
                    )

                    row.downButton =
                        downButton

                    local statusDropdown =
                        CreateWGRDropdown(
                            row,
                            76,
                            22
                        )

                    statusDropdown:SetPoint(
                        "RIGHT",
                        row,
                        "RIGHT",
                        -1,
                        0
                    )

                    row.statusDropdown =
                        statusDropdown

                    frame.rosterRows[
                        index
                    ] =
                        row
                end

                row:ClearAllPoints()

                row:SetPoint(
                    "TOPLEFT",
                    rosterContent,
                    "TOPLEFT",
                    0,
                    -(
                        (
                            index
                            - 1
                            + (
                                index
                                    >= frame.WGRWarbandRosterPosition
                                and 1
                                or 0
                            )
                        )
                        * 34
                    )
                )

                local character =
                    FindCharacterByName(
                        characterName
                    )

                local remembered =
                    GetRememberedSpec(
                        characterName
                    )

                local actualPriority =
                    priorityIndex[
                        string.lower(
                            characterName
                        )
                    ] or index

                row.priorityText:SetText(
                    tostring(actualPriority)
                )

                WGRRosterSetFittedCharacterDisplayName(
                    row.nameText,
                    characterName
                )

                row.WGRCharacterName =
                    characterName

                row.WGRHeldGearSummary =
                    WGRRosterHeldGearSummary(
                        characterName
                    )

                row.WGRHeldGearCount =
                    row.WGRHeldGearSummary
                    and tonumber(
                        row.WGRHeldGearSummary.total
                    )
                    or 0

                if row.heldGearButton then
                    row.heldGearButton:SetShown(
                        row.WGRHeldGearCount > 0
                    )

                    row.heldGearButton.count:SetText(
                        row.WGRHeldGearCount > 0
                        and tostring(
                            row.WGRHeldGearCount
                        )
                        or ""
                    )

                    row.heldGearButton.WGRCharacterName =
                        characterName

                    row.heldGearButton:SetScript(
                        "OnEnter",
                        function(self)
                            WGRShowHeldGearTooltip(
                                self,
                                self.WGRCharacterName
                            )
                        end
                    )

                    row.heldGearButton:SetScript(
                        "OnLeave",
                        function()
                            GameTooltip:Hide()
                        end
                    )

                    row.heldGearButton:SetScript(
                        "OnClick",
                        function(self)
                            local target =
                                self.WGRCharacterName

                            if not target or target == "" then
                                return
                            end

                            GameTooltip:Hide()
                            WGRShowMainTab("GEAR_FINDER")

                            if frame.ShowGearSearchForCharacter then
                                frame.ShowGearSearchForCharacter(
                                    target
                                )
                            end
                        end
                    )
                end

                row.dragHandle:SetScript(
                    "OnDragStart",
                    function(self)
                        local mode =
                            WarboundGearRouterDB.interface.rosterViewSort
                            or "PRIORITY"

                        local direction =
                            WarboundGearRouterDB.interface.rosterSortDirections
                            and WarboundGearRouterDB.interface.rosterSortDirections.PRIORITY
                            or "ASC"

                        if mode ~= "PRIORITY"
                            or direction ~= "ASC"
                        then
                            return
                        end

                        frame.WGRDraggedCharacter =
                            row.WGRCharacterName

                        frame.WGRDraggedRow =
                            row

                        if row.dragHighlight then
                            row.dragHighlight:Show()
                        end

                        frame.WGRCurrentInsertSlot =
                            nil

                        WGRUpdateInsertionPreview()
                    end
                )

                row.dragHandle:SetScript(
                    "OnDragStop",
                    function(self)
                        if row.dragHighlight then
                            row.dragHighlight:Hide()
                        end

                        local draggedCharacter =
                            frame.WGRDraggedCharacter

                        frame.WGRDraggedCharacter =
                            nil
                        frame.WGRDraggedRow =
                            nil

                        insertionPreview:Hide()

                        if not draggedCharacter then
                            return
                        end

                        insertionPreview:Hide()

                        local priority =
                            GetRoutingPriority()

                        local insertSlot =
                            frame.WGRCurrentInsertSlot
                            or WGRGetRosterInsertSlot(
                                rosterContent,
                                #priority
                            )

                        frame.WGRCurrentInsertSlot =
                            nil

                        if not insertSlot then
                            return
                        end

                        local currentIndex = nil

                        for index, name
                            in ipairs(priority)
                        do
                            if string.lower(name)
                                == string.lower(
                                    draggedCharacter
                                )
                            then
                                currentIndex =
                                    index
                                break
                            end
                        end

                        if not currentIndex then
                            return
                        end

                        if insertSlot == currentIndex
                            or insertSlot == currentIndex + 1
                        then
                            return
                        end

                        WGRSavePriorityBackup(
                            "Priority before drag-and-drop move"
                        )

                        if WGRMovePriorityToSlot(
                            draggedCharacter,
                            insertSlot
                        )
                        then
                            frame.UpdateRoster()
                            WGRMailUpdateTrackerFrame()

                            print(
                                "|cff00ff00WBGR:|r Moved "
                                .. draggedCharacter
                                .. " to priority "
                                .. tostring(
                                    (
                                        WGRRosterPriorityIndex(
                                            GetRoutingPriority()
                                        )[
                                            string.lower(
                                                draggedCharacter
                                            )
                                        ]
                                    )
                                    or "?"
                                )
                                .. "."
                            )
                        end
                    end
                )

                row.dragHandle:SetScript(
                    "OnEnter",
                    function(self)
                        if self.gripBars then
                            for _, bar
                                in ipairs(
                                    self.gripBars
                                )
                            do
                                bar:SetColorTexture(
                                    1.00,
                                    0.82,
                                    0.00,
                                    1.00
                                )
                            end
                        end

                        GameTooltip:SetOwner(
                            self,
                            "ANCHOR_RIGHT"
                        )

                        GameTooltip:AddLine(
                            "Drag to Reorder",
                            1.00,
                            0.82,
                            0.00
                        )

                        GameTooltip:AddLine(
                            "Drag this handle to move the character in Priority / Ascending view.",
                            0.85,
                            0.85,
                            0.85,
                            true
                        )

                        GameTooltip:Show()
                    end
                )

                row.dragHandle:SetScript(
                    "OnLeave",
                    function(self)
                        if self.gripBars then
                            for _, bar
                                in ipairs(
                                    self.gripBars
                                )
                            do
                                bar:SetColorTexture(
                                    0.78,
                                    0.78,
                                    0.78,
                                    0.95
                                )
                            end
                        end

                        GameTooltip:Hide()
                    end
                )

                local classID =
                    GetCharacterClassID(
                        characterName,
                        character
                    )

                local classInfo =
                    classID
                    and C_CreatureInfo
                    and C_CreatureInfo.GetClassInfo
                    and C_CreatureInfo.GetClassInfo(
                        classID
                    )

                local classColor =
                    classInfo
                    and classInfo.classFile
                    and RAID_CLASS_COLORS[
                        classInfo.classFile
                    ]

                if classColor then
                    row.nameText:SetTextColor(
                        classColor.r,
                        classColor.g,
                        classColor.b
                    )
                else
                    row.nameText:SetTextColor(
                        1.00,
                        1.00,
                        1.00
                    )
                end

                local currentName =
                    UnitName(
                        "player"
                    )

                if row.highlight then
                    row.highlight:SetShown(
                        currentName
                        and string.lower(
                            currentName
                        ) == string.lower(
                            characterName
                        )
                    )
                end

                local fullClassName =
                    WGRGetRosterClassName(
                        characterName,
                        character
                    )

                row.classText:SetText(
                    WGRClassAbbreviations[fullClassName]
                    or fullClassName
                )

                local fullSpecName =
                    remembered
                    and remembered.specName
                    or nil

                local knownLevel =
                    character
                    and WGRDataProviderHas("GetCharacterLevel")
                    and tonumber(WGRDataGetCharacterLevel(character))
                    or nil

                local specDisplay = "?"

                -- A known sub-level-10 character has no specialization by
                -- design. Blank communicates "not applicable yet"; '?' is
                -- reserved for characters old enough to have a spec whose
                -- spec is unknown, or for characters whose level is unknown.
                if knownLevel and knownLevel < 10 then
                    specDisplay = ""
                elseif fullSpecName and fullSpecName ~= "" then
                    specDisplay =
                        WGRSpecAbbreviations[fullSpecName]
                        or fullSpecName
                end

                row.specText:SetText(
                    specDisplay
                )

                row.levelText:SetText(
                    tostring(
                        WGRRosterLevel(
                            characterName
                        )
                    )
                )

                local rosterItemLevel =
                    WGRRosterItemLevel(
                        characterName
                    )

                row.itemLevelText:SetText(
                    rosterItemLevel > 0
                    and tostring(
                        math.floor(
                            rosterItemLevel
                            + 0.5
                        )
                    )
                    or "?"
                )

                row.playtimeText:SetText(
                    WGRFormatRosterPlaytime(
                        WGRRosterPlaytime(
                            characterName
                        )
                    )
                )

                row.specModeButton:SetValueText(
                    WGRGetCharacterSpecModeDisplay(
                        characterName
                    )
                )

                row.specModeButton:SetScript(
                    "OnClick",
                    function(self)
                        MenuUtil.CreateContextMenu(
                            self,
                            function(ownerRegion, rootDescription)
                                rootDescription:CreateTitle(
                                    characterName
                                    .. " Spec Mode"
                                )

                                rootDescription:CreateRadio(
                                    "Global ("
                                        .. (
                                            WGRSpecModeLabels[
                                                WarboundGearRouterDB.routingSettings.specMode
                                            ]
                                            or "Current Spec Only"
                                        )
                                        .. ")",
                                    function()
                                        local override =
                                            WGRGetCharacterOverride(
                                                characterName
                                            )

                                        return not override
                                            or not override.specMode
                                    end,
                                    function()
                                        WGRSetCharacterSpecMode(
                                            characterName,
                                            "GLOBAL"
                                        )

                                        frame.customSpecsPanel:Hide()
                                        frame.UpdateRoster()
                                        WGRRefreshGearFinderIfOpen()
                                    end
                                )

                                for _, mode
                                    in ipairs({
                                        "CURRENT",
                                        "ALL",
                                        "CUSTOM",
                                    })
                                do
                                    local value =
                                        mode

                                    rootDescription:CreateRadio(
                                        WGRSpecModeLabels[value],
                                        function()
                                            local override =
                                                WGRGetCharacterOverride(
                                                    characterName
                                                )

                                            return override
                                                and override.specMode
                                                    == value
                                        end,
                                        function()
                                            WGRSetCharacterSpecMode(
                                                characterName,
                                                value
                                            )

                                            frame.UpdateRoster()
                                            WGRRefreshGearFinderIfOpen()

                                            if value == "CUSTOM" then
                                                C_Timer.After(
                                                    0.05,
                                                    function()
                                                        frame.ShowCustomSpecsPanel(
                                                            characterName,
                                                            self
                                                        )
                                                    end
                                                )
                                            else
                                                frame.customSpecsPanel:Hide()
                                            end
                                        end
                                    )
                                end

                                if WGRGetEffectiveSpecMode(
                                    characterName
                                ) == "CUSTOM"
                                then
                                    rootDescription:CreateDivider()

                                    rootDescription:CreateButton(
                                        "Edit Custom Specs...",
                                        function()
                                            C_Timer.After(
                                                0.05,
                                                function()
                                                    frame.ShowCustomSpecsPanel(
                                                        characterName,
                                                        self
                                                    )
                                                end
                                            )
                                        end
                                    )
                                end
                            end
                        )
                    end
                )

                local weaponMode=WGRGetCharacterWeaponMode(characterName)
                row.weaponModeButton:SetValueText(WGRWeaponModeLabels[weaponMode] or "All Eligible")
                row.weaponModeButton:SetScript("OnEnter",function(self)
                    if WGRGetCharacterWeaponMode(characterName)=="SAVED" then
                        GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
                        GameTooltip:SetText("Saved Setup",1,0.82,0)
                        GameTooltip:AddLine(
                            "Uses the weapon setup you last equipped for each spec. If a spec has no saved setup, WBGR uses the best compatible setup already saved on that character. If only part of a compatible setup is available, WBGR uses that partial setup. If no compatible setup is known, WBGR uses All Eligible weapons for that spec.",
                            1,1,1,true
                        )

                        local character =
                            FindCharacterByName(characterName)

                        local specIDs =
                            WGRGetRoutingSpecIDs(
                                characterName,
                                character
                            )

                        local addedInherited = false

                        for _, specID
                            in ipairs(specIDs or {})
                        do
                            local profile,
                                  baseline =
                                WGRGetSpecWeaponProfile(
                                    characterName,
                                    specID
                                )

                            if profile == "SAVED_SETUP"
                                and baseline
                                and baseline.inherited
                            then
                                if not addedInherited then
                                    GameTooltip:AddLine(" ")
                                    addedInherited = true
                                end

                                GameTooltip:AddLine(
                                    (
                                        WGRSpecNamesByID[specID]
                                        or tostring(specID)
                                    )
                                    .. ": "
                                    .. (
                                        WGRDescribeInheritedBaseline(baseline)
                                        or "Inherited setup"
                                    ),
                                    1,0.82,0,true
                                )
                            elseif profile == "ALL_ELIGIBLE"
                                and not WGRGetSpecWeaponBaseline(
                                    characterName,
                                    specID
                                )
                            then
                                if not addedInherited then
                                    GameTooltip:AddLine(" ")
                                    addedInherited = true
                                end

                                GameTooltip:AddLine(
                                    (
                                        WGRSpecNamesByID[specID]
                                        or tostring(specID)
                                    )
                                    .. ": No compatible saved setup; using All Eligible.",
                                    0.8,0.8,0.8,true
                                )
                            end
                        end

                        GameTooltip:Show()
                    end
                end)
                row.weaponModeButton:SetScript("OnLeave",function() GameTooltip:Hide() end)
                row.weaponModeButton:SetScript("OnClick",function(self)
                    MenuUtil.CreateContextMenu(self,function(owner,root)
                        root:CreateTitle(characterName.." Weapons")
                        for _,mode in ipairs({"ALL","SAVED","CUSTOM"}) do local value=mode
                            root:CreateRadio(WGRWeaponModeLabels[value],function() return WGRGetCharacterWeaponMode(characterName)==value end,function()
                                WGRSetCharacterWeaponMode(characterName,value)
                                frame.UpdateRoster(); RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()

                                if frame.UpdateGlobalWeaponOverrideHelp then
                                    frame.UpdateGlobalWeaponOverrideHelp()
                                end

                                if value=="CUSTOM" then
                                    C_Timer.After(.05,function() frame.ShowCustomWeaponsPanel(characterName,self) end)
                                else
                                    frame.customWeaponsPanel:Hide()
                                end
                            end)
                        end
                        if WGRGetCharacterWeaponMode(characterName)=="CUSTOM" then
                            root:CreateDivider(); root:CreateButton("Edit Custom Weapons...",function() C_Timer.After(.05,function() frame.ShowCustomWeaponsPanel(characterName,self) end) end)
                        end
                    end)
                end)

                row.thresholdDropdown:SetValueText(
                    WGRGetCharacterThresholdDisplay(
                        characterName
                    )
                )

                row.thresholdDropdown:SetScript(
                    "OnClick",
                    function(self)
                        MenuUtil.CreateContextMenu(
                            self,
                            function(ownerRegion, rootDescription)
                                rootDescription:CreateTitle(
                                    characterName
                                        .. " Upgrade Threshold"
                                )

                                rootDescription:CreateRadio(
                                    "Global (+"
                                        .. tostring(
                                            WGRGetGlobalUpgradeThreshold()
                                        )
                                        .. ")",
                                    function()
                                        return
                                            WGRGetCharacterThresholdOverride(
                                                characterName
                                            ) == nil
                                    end,
                                    function()
                                        WGRSetCharacterThreshold(
                                            characterName,
                                            "GLOBAL"
                                        )
                                        frame.UpdateRoster()
                                    end
                                )

                                for _, threshold
                                    in ipairs(
                                        WGRThresholdChoices
                                    )
                                do
                                    local value =
                                        threshold

                                    rootDescription:CreateRadio(
                                        "+"
                                            .. tostring(
                                                value
                                            ),
                                        function()
                                            return
                                                WGRGetCharacterThresholdOverride(
                                                    characterName
                                                ) == value
                                        end,
                                        function()
                                            WGRSetCharacterThreshold(
                                                characterName,
                                                value
                                            )
                                            frame.UpdateRoster()
                                        end
                                    )
                                end

                                rootDescription:CreateDivider()

                                rootDescription:CreateButton(
                                    "Custom...",
                                    function()
                                        C_Timer.After(
                                            0.05,
                                            function()
                                                frame.ShowCustomThresholdPanel(
                                                    characterName,
                                                    self
                                                )
                                            end
                                        )
                                    end
                                )
                            end
                        )
                    end
                )

                local priorityView =
                    (
                        WarboundGearRouterDB.interface.rosterViewSort
                        or "PRIORITY"
                    ) == "PRIORITY"

                local priorityAscending =
                    (
                        WarboundGearRouterDB.interface.rosterSortDirections
                        and WarboundGearRouterDB.interface.rosterSortDirections.PRIORITY
                        or "ASC"
                    ) == "ASC"

                row.dragHandle:SetEnabled(
                    priorityView
                    and priorityAscending
                )

                row.dragHandle:SetAlpha(
                    priorityView
                    and priorityAscending
                    and 1.00
                    or 0.30
                )

                row.upButton:SetEnabled(
                    priorityView
                    and priorityAscending
                    and actualPriority > 1
                )

                row.downButton:SetEnabled(
                    priorityView
                    and priorityAscending
                    and actualPriority < #priority
                )

                local ignored =
                    WGRIsCharacterIgnored(
                        characterName
                    )

                if ignored then
                    row.statusDropdown:SetValueText(
                        "Ignored"
                    )

                    row:SetAlpha(
                        0.42
                    )
                else
                    row.statusDropdown:SetValueText(
                        "Active"
                    )

                    row:SetAlpha(
                        1.00
                    )
                end

                row.statusDropdown:SetScript(
                    "OnClick",
                    function(self)
                        MenuUtil.CreateContextMenu(
                            self,
                            function(ownerRegion, rootDescription)
                                rootDescription:CreateTitle(
                                    characterName
                                        .. " Status"
                                )

                                rootDescription:CreateRadio(
                                    "Active",
                                    function()
                                        return
                                            not WGRIsCharacterIgnored(
                                                characterName
                                            )
                                    end,
                                    function()
                                        WGRSetCharacterIgnored(
                                            characterName,
                                            false
                                        )

                                        frame.UpdateRoster()
                                    end
                                )

                                rootDescription:CreateRadio(
                                    "Ignored",
                                    function()
                                        return
                                            WGRIsCharacterIgnored(
                                                characterName
                                            )
                                    end,
                                    function()
                                        WGRSetCharacterIgnored(
                                            characterName,
                                            true
                                        )

                                        frame.UpdateRoster()
                                    end
                                )

                                rootDescription:CreateButton(
                                    "Removed",
                                    function()
                                        StaticPopup_Show(
                                            "WGR_CONFIRM_REMOVE_CHARACTER",
                                            characterName,
                                            nil,
                                            {
                                                characterName =
                                                    characterName,
                                                frame =
                                                    frame,
                                            }
                                        )
                                    end
                                )
                            end
                        )
                    end
                )

                row.upButton:SetScript(
                    "OnClick",
                    function()
                        if WGRMovePriority(
                            characterName,
                            -1
                        )
                        then
                            frame.UpdateRoster()
                        end
                    end
                )

                row.downButton:SetScript(
                    "OnClick",
                    function()
                        if WGRMovePriority(
                            characterName,
                            1
                        )
                        then
                            frame.UpdateRoster()
                        end
                    end
                )


                row:Show()
            end

            frame.warbandRosterRow:ClearAllPoints()
            frame.warbandRosterRow:SetPoint(
                "TOPLEFT",
                rosterContent,
                "TOPLEFT",
                0,
                -(
                    (frame.WGRWarbandRosterPosition - 1)
                    * 34
                )
            )
            frame.warbandRosterRow.heldGearButton:SetShown(
                frame.WGRWarbandHeldCount > 0
            )
            frame.warbandRosterRow.heldGearButton.count:SetText(
                frame.WGRWarbandHeldCount > 0
                and tostring(frame.WGRWarbandHeldCount)
                or ""
            )
            frame.warbandRosterRow:Show()

            if rosterScroll.UpdateScrollChildRect then
                rosterScroll:UpdateScrollChildRect()
            end
        end

    -- ========================================================
    -- SETTINGS PAGE
    -- ========================================================
    local settingsPage =
        CreateFrame(
            "Frame",
            nil,
            frame
        )

    settingsPage:SetAllPoints(
        mailPage
    )

    settingsPage:Hide()

    frame.settingsPage =
        settingsPage

    local settingsTitle =
        settingsPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    settingsTitle:SetPoint(
        "TOPLEFT",
        settingsPage,
        "TOPLEFT",
        0,
        0
    )
    settingsTitle:SetText("Settings")

    local settingsTabs = {}
    local settingsPanels = {}

    local function CreateSettingsPanel(key)
        local panel =
            CreateFrame(
                "Frame",
                nil,
                settingsPage
            )

        panel:SetPoint(
            "TOPLEFT",
            settingsPage,
            "TOPLEFT",
            0,
            -78
        )

        panel:SetPoint(
            "BOTTOMRIGHT",
            settingsPage,
            "BOTTOMRIGHT",
            0,
            0
        )

        panel:Hide()
        settingsPanels[key] = panel
        return panel
    end

    local eligiblePanel =
        CreateSettingsPanel("ELIGIBLE")

    local routingPanel =
        CreateSettingsPanel("ROUTING")

    local appearancePanel =
        CreateSettingsPanel("APPEARANCE")

    local interfacePanel =
        CreateSettingsPanel("INTERFACE")

    local activeSettingsTab = "ELIGIBLE"

    local function WGRShowSettingsTab(key, skipRemember)
        activeSettingsTab = key

        if not skipRemember
            and WarboundGearRouterDB
            and WarboundGearRouterDB.interface
        then
            WarboundGearRouterDB.interface.lastSettingsTab =
                key
        end

        for panelKey, panel
            in pairs(settingsPanels)
        do
            panel:SetShown(
                panelKey == key
            )
        end

        for tabKey, button
            in pairs(settingsTabs)
        do
            if button.label then
                if tabKey == key then
                    button.label:SetTextColor(
                        1.00,
                        0.82,
                        0.00
                    )

                    button:SetBackdropColor(
                        0.10,
                        0.10,
                        0.10,
                        0.98
                    )
                else
                    button.label:SetTextColor(
                        1.00,
                        1.00,
                        1.00
                    )

                    button:SetBackdropColor(
                        0.04,
                        0.04,
                        0.04,
                        0.92
                    )
                end
            end
        end
    end

    frame.ShowSettingsTab =
        WGRShowSettingsTab

    local function CreateSettingsTab(
        key,
        text,
        x,
        width
    )
        local button =
            CreateFrame(
                "Button",
                nil,
                settingsPage,
                "BackdropTemplate"
            )

        button:SetSize(
            width,
            26
        )

        button:SetPoint(
            "TOPLEFT",
            settingsPage,
            "TOPLEFT",
            x,
            -36
        )

        button:SetBackdrop(
            {
                bgFile =
                    "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile =
                    "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true,
                tileSize = 16,
                edgeSize = 9,
                insets = {
                    left = 3,
                    right = 3,
                    top = 3,
                    bottom = 3,
                },
            }
        )

        button:SetBackdropColor(
            0.04,
            0.04,
            0.04,
            0.92
        )

        local label =
            button:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontNormal"
            )

        label:SetPoint(
            "CENTER",
            button,
            "CENTER",
            0,
            0
        )

        label:SetText(
            text
        )

        button.label =
            label

        button:SetScript(
            "OnClick",
            function()
                WGRShowSettingsTab(
                    key
                )
            end
        )

        button:SetScript(
            "OnEnter",
            function(self)
                if activeSettingsTab ~= key then
                    self:SetBackdropColor(
                        0.12,
                        0.12,
                        0.12,
                        0.96
                    )
                end
            end
        )

        button:SetScript(
            "OnLeave",
            function(self)
                if activeSettingsTab ~= key then
                    self:SetBackdropColor(
                        0.04,
                        0.04,
                        0.04,
                        0.92
                    )
                end
            end
        )

        settingsTabs[key] =
            button
    end

    CreateSettingsTab(
        "ELIGIBLE",
        "Eligible Gear",
        0,
        150
    )

    CreateSettingsTab(
        "ROUTING",
        "Routing",
        152,
        120
    )

    CreateSettingsTab(
        "APPEARANCE",
        "Appearance",
        274,
        135
    )

    CreateSettingsTab(
        "INTERFACE",
        "Interface",
        411,
        120
    )

    -- ELIGIBLE GEAR
    local eligibleTitle =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    eligibleTitle:SetPoint(
        "TOPLEFT",
        eligiblePanel,
        "TOPLEFT",
        0,
        0
    )
    eligibleTitle:SetText("Eligible Gear")

    local qualityLabel =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    qualityLabel:SetPoint(
        "TOPLEFT",
        eligibleTitle,
        "BOTTOMLEFT",
        0,
        -14
    )
    qualityLabel:SetText("Minimum Item Quality:")

    local qualityNames = {
        [0] = "Poor (Gray)",
        [1] = "Common (White)",
        [2] = "Uncommon (Green)",
        [3] = "Rare (Blue)",
        [4] = "Epic (Purple)",
    }

    local qualityDropdown =
        CreateWGRDropdown(
            eligiblePanel,
            165,
            22
        )

    qualityDropdown:SetPoint(
        "LEFT",
        qualityLabel,
        "RIGHT",
        14,
        0
    )

    local function WGRUpdateQualityDropdown()
        qualityDropdown:SetValueText(
            qualityNames[
                WarboundGearRouterDB.eligibleGear.minimumQuality
            ] or "Uncommon (Green)"
        )
    end

    qualityDropdown:SetScript(
        "OnClick",
        function(self)
            MenuUtil.CreateContextMenu(
                self,
                function(ownerRegion, rootDescription)
                    rootDescription:CreateTitle(
                        "Minimum Item Quality"
                    )

                    for quality = 0, 4 do
                        local value = quality

                        rootDescription:CreateRadio(
                            qualityNames[value],
                            function()
                                return
                                    WarboundGearRouterDB.eligibleGear.minimumQuality
                                    == value
                            end,
                            function()
                                WarboundGearRouterDB.eligibleGear.minimumQuality =
                                    value
                                WGRUpdateQualityDropdown()
                                RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
                            end
                        )
                    end
                end
            )
        end
    )

    WGRUpdateQualityDropdown()

    local includeLabel =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    includeLabel:SetPoint(
        "TOPLEFT",
        qualityLabel,
        "BOTTOMLEFT",
        0,
        -25
    )
    includeLabel:SetText("Include:")

    local warboundCheck =
        CreateFrame(
            "CheckButton",
            nil,
            eligiblePanel,
            "UICheckButtonTemplate"
        )

    warboundCheck:SetPoint(
        "LEFT",
        includeLabel,
        "RIGHT",
        10,
        0
    )

    local warboundLabel =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    warboundLabel:SetPoint(
        "LEFT",
        warboundCheck,
        "RIGHT",
        2,
        0
    )
    warboundLabel:SetText("Warbound")

    local boeCheck =
        CreateFrame(
            "CheckButton",
            nil,
            eligiblePanel,
            "UICheckButtonTemplate"
        )

    boeCheck:SetPoint(
        "LEFT",
        warboundLabel,
        "RIGHT",
        28,
        0
    )

    local boeLabel =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    boeLabel:SetPoint(
        "LEFT",
        boeCheck,
        "RIGHT",
        2,
        0
    )
    boeLabel:SetText("Bind on Equip")

    warboundCheck:SetChecked(
        WarboundGearRouterDB.eligibleGear.warbound
    )

    boeCheck:SetChecked(
        WarboundGearRouterDB.eligibleGear.boe
    )

    local function WGRUpdateEligibleGear()
        WarboundGearRouterDB.eligibleGear.warbound =
            warboundCheck:GetChecked()
            and true
            or false

        WarboundGearRouterDB.eligibleGear.boe =
            boeCheck:GetChecked()
            and true
            or false

        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
    end

    warboundCheck:SetScript(
        "OnClick",
        WGRUpdateEligibleGear
    )

    boeCheck:SetScript(
        "OnClick",
        WGRUpdateEligibleGear
    )

    local ignoredTitle =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    ignoredTitle:SetPoint(
        "TOPLEFT",
        includeLabel,
        "BOTTOMLEFT",
        0,
        -34
    )

    ignoredTitle:SetText(
        "Ignored Items:"
    )

    local ignoredHelp =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    ignoredHelp:SetPoint(
        "TOPLEFT",
        ignoredTitle,
        "BOTTOMLEFT",
        0,
        -6
    )
    ignoredHelp:SetWidth(900)
    ignoredHelp:SetJustifyH("LEFT")

    ignoredHelp:SetTextColor(
        0.68,
        0.68,
        0.68
    )

    ignoredHelp:SetText(
        "Right-click in Gear Finder, or hover an item and use /wbgr ignore. Use Unignore below or /wbgr unignore to restore it."
    )

    eligiblePanel.ignoredItemHeader =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )
    eligiblePanel.ignoredItemHeader:SetPoint(
        "TOPLEFT",
        ignoredHelp,
        "BOTTOMLEFT",
        48,
        -10
    )
    eligiblePanel.ignoredItemHeader:SetText("Item")

    eligiblePanel.ignoredLocationHeader =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )
    eligiblePanel.ignoredLocationHeader:SetPoint(
        "LEFT",
        eligiblePanel.ignoredItemHeader,
        "LEFT",
        342,
        0
    )
    eligiblePanel.ignoredLocationHeader:SetText("Last Known Location")

    eligiblePanel.ignoredUnignoreHeader =
        eligiblePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )
    eligiblePanel.ignoredUnignoreHeader:SetWidth(86)
    eligiblePanel.ignoredUnignoreHeader:SetJustifyH("CENTER")
    eligiblePanel.ignoredUnignoreHeader:SetPoint(
        "TOPLEFT",
        ignoredHelp,
        "BOTTOMLEFT",
        777,
        -10
    )
    eligiblePanel.ignoredUnignoreHeader:SetText("Unignore")

    local ignoredScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            eligiblePanel,
            "UIPanelScrollFrameTemplate"
        )

    ignoredScroll:SetPoint(
        "TOPLEFT",
        eligiblePanel.ignoredItemHeader,
        "BOTTOMLEFT",
        -48,
        -6
    )

    ignoredScroll:SetPoint(
        "BOTTOMRIGHT",
        eligiblePanel,
        "BOTTOMRIGHT",
        -24,
        0
    )

    local ignoredContent =
        CreateFrame(
            "Frame",
            nil,
            ignoredScroll
        )

    ignoredContent:SetPoint(
        "TOPLEFT",
        ignoredScroll,
        "TOPLEFT",
        0,
        0
    )
    ignoredContent:SetHeight(
        1
    )

    local function WGRUpdateIgnoredContentWidth()
        local scrollWidth =
            ignoredScroll:GetWidth()
            or 0

        if scrollWidth > 20 then
            ignoredContent:SetWidth(
                scrollWidth - 20
            )
        end
    end

    ignoredScroll:SetScript(
        "OnSizeChanged",
        WGRUpdateIgnoredContentWidth
    )

    ignoredScroll:SetScript(
        "OnShow",
        WGRUpdateIgnoredContentWidth
    )

    ignoredScroll:SetScrollChild(
        ignoredContent
    )

    WGRUpdateIgnoredContentWidth()

    local ignoredRows = {}

    local function WGRIgnoredLocationForItem(
        itemID,
        savedLocation
    )
        local locations = {}
        local seen = {}

        local function AddLocation(text)
            if text
                and text ~= ""
                and not seen[text]
            then
                seen[text] = true
                locations[#locations + 1] =
                    text
            end
        end

        local currentName =
            UnitName("player")
            or "Current Character"

        for bagID = 0, 4 do
            local slots =
                C_Container.GetContainerNumSlots(
                    bagID
                )
                or 0

            for slotID = 1, slots do
                local info =
                    C_Container.GetContainerItemInfo(
                        bagID,
                        slotID
                    )

                if info
                    and info.itemID == itemID
                then
                    AddLocation(
                        currentName
                        .. " — Bags"
                    )
                    break
                end
            end
        end

        local function ScanBankType(
            bankType,
            label
        )
            if not C_Bank
                or not C_Bank.FetchPurchasedBankTabIDs
                or bankType == nil
            then
                return
            end

            local ok, tabIDs =
                pcall(
                    C_Bank.FetchPurchasedBankTabIDs,
                    bankType
                )

            if not ok
                or type(tabIDs) ~= "table"
            then
                return
            end

            for _, bagID
                in ipairs(tabIDs)
            do
                local slots =
                    C_Container.GetContainerNumSlots(
                        bagID
                    )
                    or 0

                for slotID = 1, slots do
                    local info =
                        C_Container.GetContainerItemInfo(
                            bagID,
                            slotID
                        )

                    if info
                        and info.itemID == itemID
                    then
                        AddLocation(label)
                        break
                    end
                end
            end
        end

        if Enum
            and Enum.BankType
        then
            ScanBankType(
                Enum.BankType.Character,
                currentName
                    .. " — Personal Bank"
            )

            ScanBankType(
                Enum.BankType.Account,
                "Warband Bank"
            )
        end

        if #locations == 0 then
            AddLocation(
                savedLocation
                or "Unknown"
            )
        end

        return table.concat(
            locations,
            " • "
        )
    end

    local function WGRCreateIgnoredRow(index)
        local row =
            CreateFrame(
                "Frame",
                nil,
                ignoredContent
            )

        row:SetHeight(
            40
        )

        row:SetPoint(
            "TOPLEFT",
            ignoredContent,
            "TOPLEFT",
            0,
            -(
                (index - 1)
                * 41
            )
        )

        row:SetPoint(
            "RIGHT",
            ignoredContent,
            "RIGHT",
            0,
            0
        )

        local bg =
            row:CreateTexture(
                nil,
                "BACKGROUND"
            )
        bg:SetAllPoints()
        local shade =
            index % 2 == 0
            and 0.10
            or 0.05
        bg:SetColorTexture(
            shade,
            shade,
            shade,
            index % 2 == 0
                and 0.30
                or 0.18
        )

        local icon =
            row:CreateTexture(
                nil,
                "ARTWORK"
            )
        icon:SetSize(34, 34)
        icon:SetPoint(
            "LEFT",
            row,
            "LEFT",
            4,
            0
        )

        local name =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )
        name:SetPoint(
            "LEFT",
            row,
            "LEFT",
            48,
            0
        )
        name:SetWidth(330)
        name:SetJustifyH("LEFT")

        local location =
            row:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )
        location:SetPoint(
            "LEFT",
            row,
            "LEFT",
            390,
            0
        )
        location:SetWidth(360)
        location:SetJustifyH("LEFT")
        location:SetTextColor(
            0.62,
            0.62,
            0.62
        )

        local remove =
            CreateFrame(
                "Button",
                nil,
                row,
                "UIPanelButtonTemplate"
            )
        remove:SetSize(86, 22)
        remove:SetPoint(
            "RIGHT",
            row,
            "RIGHT",
            -8,
            0
        )
        remove:SetText("Unignore")

        row.bg = bg
        row.icon = icon
        row.name = name
        row.location = location
        row.remove = remove

        ignoredRows[index] = row
        return row
    end

    WGRRefreshIgnoredItemsUI =
        function()
            local entries =
                WGRGetIgnoredItems
                and WGRGetIgnoredItems()
                or {}

            for index, entry
                in ipairs(entries)
            do
                local row =
                    ignoredRows[index]
                    or WGRCreateIgnoredRow(index)

                local texture =
                    entry.itemLink
                    and C_Item.GetItemIconByID(
                        entry.itemLink
                    )
                    or C_Item.GetItemIconByID(
                        entry.itemID
                    )

                row.icon:SetTexture(texture)

                local itemName =
                    entry.name
                    or (
                        "Item "
                        .. tostring(entry.itemID)
                    )

                row.name:SetText(itemName)

                local liveLocation =
                    WGRIgnoredLocationForItem(
                        entry.itemID,
                        entry.lastKnownLocation
                    )

                entry.lastKnownLocation =
                    liveLocation

                row.location:SetText(
                    liveLocation
                )

                row.remove:SetScript(
                    "OnClick",
                    function()
                        WGRShowUnignoreItemConfirmation(
                            entry.itemID,
                            itemName,
                            liveLocation
                                or entry.lastKnownLocation
                                or "Unknown"
                        )
                    end
                )

                -- Ignored-item rows use the fixed 40px layout established by
                -- WGRCreateIgnoredRow().  Do not run To Do row measurement here:
                -- those controls do not exist on ignored rows and aborting this
                -- refresh after row 1 hides every later ignored item.
                row:SetHeight(40)
                row:Show()
            end

            for index =
                #entries + 1,
                #ignoredRows
            do
                ignoredRows[index]:Hide()
            end

            ignoredContent:SetHeight(
                math.max(
                    1,
                    #entries * 41
                )
            )

            ignoredTitle:SetText(
                "Ignored Items ("
                .. tostring(#entries)
                .. "):"
            )
        end

    -- Ignored-item locations are display-only information for
    -- Settings > Eligible Gear.  Do not rescan bags/banks for every
    -- Gear Finder refresh while this panel is hidden.
    WGRRefreshIgnoredItemLocations =
        function()
            if not eligiblePanel:IsVisible() then
                return
            end

            if WGRRefreshIgnoredItemsUI then
                WGRRefreshIgnoredItemsUI()
            end
        end

    -- Populate/refresh the ignored-item list when the user actually
    -- opens Settings > Eligible Gear.  This keeps its displayed
    -- locations current without putting that scan on Gear Finder's
    -- normal refresh path.
    settingsPage:HookScript(
        "OnShow",
        function()
            if eligiblePanel:IsVisible()
                and WGRRefreshIgnoredItemsUI
            then
                WGRRefreshIgnoredItemsUI()
            end
        end
    )

    eligiblePanel:HookScript(
        "OnShow",
        function()
            if settingsPage:IsVisible()
                and WGRRefreshIgnoredItemsUI
            then
                WGRRefreshIgnoredItemsUI()
            end
        end
    )

    -- ROUTING
    local routingTitle =
        routingPanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    routingTitle:SetPoint(
        "TOPLEFT",
        routingPanel,
        "TOPLEFT",
        0,
        0
    )
    routingTitle:SetText("Routing")

    routingPanel.routingScroll =
        CreateFrame(
            "ScrollFrame",
            nil,
            routingPanel,
            "UIPanelScrollFrameTemplate"
        )
    routingPanel.routingScroll:SetPoint(
        "TOPLEFT",
        routingTitle,
        "BOTTOMLEFT",
        0,
        -2
    )
    routingPanel.routingScroll:SetPoint(
        "BOTTOMRIGHT",
        routingPanel,
        "BOTTOMRIGHT",
        -28,
        0
    )

    routingPanel.routingContent =
        CreateFrame(
            "Frame",
            nil,
            routingPanel.routingScroll
        )
    routingPanel.routingContent:SetPoint(
        "TOPLEFT",
        routingPanel.routingScroll,
        "TOPLEFT",
        0,
        0
    )
    routingPanel.routingContent:SetHeight(
        720
    )
    routingPanel.routingContent:SetWidth(
        math.max(
            900,
            (
                routingPanel.routingScroll:GetWidth()
                or 0
            )
            - 8
        )
    )
    routingPanel.routingScroll:SetScrollChild(
        routingPanel.routingContent
    )

    routingPanel:HookScript(
        "OnShow",
        function()
            routingPanel.routingContent:SetWidth(
                math.max(
                    900,
                    (
                        routingPanel.routingScroll:GetWidth()
                        or 0
                    )
                    - 8
                )
            )
        end
    )
    routingPanel:HookScript(
        "OnSizeChanged",
        function()
            routingPanel.routingContent:SetWidth(
                math.max(
                    900,
                    (
                        routingPanel.routingScroll:GetWidth()
                        or 0
                    )
                    - 8
                )
            )
        end
    )

    -- Spec Modes -------------------------------------------------
    local specSection =
        routingPanel.routingContent:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )
    specSection:SetPoint("TOPLEFT", routingPanel.routingContent, "TOPLEFT", 0, -50)
    specSection:SetText("")

    local specModeLabel =
        routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    specModeLabel:SetPoint("TOPLEFT",routingPanel.routingContent,"TOPLEFT",0,-62)
    specModeLabel:SetText("Default Spec Mode:")

    local specModeDropdown = CreateWGRDropdown(routingPanel.routingContent,175,22)
    specModeDropdown:SetPoint("LEFT",specModeLabel,"RIGHT",14,0)

    local function WGRUpdateGlobalSpecModeDropdown()
        local mode=WarboundGearRouterDB.routingSettings.specMode or "CURRENT"
        if mode=="CUSTOM" then
            mode="CURRENT"
            WarboundGearRouterDB.routingSettings.specMode=mode
        end
        specModeDropdown:SetValueText(WGRSpecModeLabels[mode] or "Current Spec Only")
    end

    specModeDropdown:SetScript("OnClick",function(self)
        MenuUtil.CreateContextMenu(self,function(ownerRegion,rootDescription)
            rootDescription:CreateTitle("Default Spec Mode")
            for _,mode in ipairs({"CURRENT","ALL"}) do
                local value=mode
                rootDescription:CreateRadio(
                    WGRSpecModeLabels[value],
                    function() return WarboundGearRouterDB.routingSettings.specMode==value end,
                    function()
                        WarboundGearRouterDB.routingSettings.specMode=value
                        WGRUpdateGlobalSpecModeDropdown()
                        if frame.UpdateRoster then frame.UpdateRoster() end
                        WGRRefreshGearFinderIfOpen()
                    end
                )
            end
        end)
    end)
    WGRUpdateGlobalSpecModeDropdown()

    local function WGRSizeResetButtonToText(
        button
    )
        local textRegion =
            button
            and button:GetFontString()

        local textWidth =
            textRegion
            and textRegion:GetStringWidth()
            or 0

        button:SetSize(
            math.ceil(
                textWidth
            ) + 24,
            22
        )
    end

    local resetSpecModesButton=CreateFrame("Button",nil,routingPanel.routingContent,"UIPanelButtonTemplate")
    resetSpecModesButton:SetPoint("LEFT",specModeDropdown,"RIGHT",10,0)
    resetSpecModesButton:SetText("Reset All Specs to Default")
    WGRSizeResetButtonToText(resetSpecModesButton)
    resetSpecModesButton:SetScript("OnClick",function()
        StaticPopup_Show("WGR_CONFIRM_RESET_ALL_SPEC_MODES",nil,nil,{frame=frame})
    end)

    local specModeHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    specModeHelp:SetPoint("TOPLEFT",specModeLabel,"BOTTOMLEFT",0,-9)
    specModeHelp:SetWidth(760)
    specModeHelp:SetJustifyH("LEFT")
    specModeHelp:SetTextColor(.68,.68,.68)
    specModeHelp:SetText(
        "Configure Custom Specs in the Roster."
    )

    local belowMaxLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    belowMaxLabel:SetPoint("TOPLEFT",specModeHelp,"BOTTOMLEFT",0,-18)
    belowMaxLabel:SetText("Below Max Level Spec Mode:")

    local underMaxAllSpecsButton=CreateFrame("Button",nil,routingPanel.routingContent,"UIPanelButtonTemplate")
    underMaxAllSpecsButton:SetSize(120,22)
    underMaxAllSpecsButton:SetPoint("LEFT",belowMaxLabel,"RIGHT",14,0)
    underMaxAllSpecsButton:SetText("Set to All Specs")
    underMaxAllSpecsButton:SetScript("OnClick",function()
        StaticPopup_Show("WGR_CONFIRM_UNDERMAX_ALL_SPECS",nil,nil,{frame=frame})
    end)

    local belowMaxHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    belowMaxHelp:SetPoint("TOPLEFT",belowMaxLabel,"BOTTOMLEFT",0,-8)
    belowMaxHelp:SetWidth(760)
    belowMaxHelp:SetJustifyH("LEFT")
    belowMaxHelp:SetTextColor(.68,.68,.68)
    belowMaxHelp:SetText(
        "Lets lower-level characters collect gear for all class specs."
    )

    -- Weapon Eligibility -----------------------------------------
    local weaponSection=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
    weaponSection:SetPoint("TOPLEFT",belowMaxHelp,"BOTTOMLEFT",0,-1)
    weaponSection:SetText("")

    local weaponDefaultLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    weaponDefaultLabel:SetPoint("TOPLEFT",belowMaxHelp,"BOTTOMLEFT",0,-24)
    weaponDefaultLabel:SetText("Default Weapon Eligibility:")

    local weaponDefaultDropdown=CreateWGRDropdown(routingPanel.routingContent,150,22)
    weaponDefaultDropdown:SetPoint("LEFT",weaponDefaultLabel,"RIGHT",14,0)

    local function WGRUpdateDefaultWeaponDropdown()
        local mode=WarboundGearRouterDB.routingSettings.weaponMode or "ALL"
        if mode~="ALL" and mode~="SAVED" then
            mode="ALL"
            WarboundGearRouterDB.routingSettings.weaponMode=mode
        end
        weaponDefaultDropdown:SetValueText(WGRWeaponModeLabels[mode] or "All Eligible")
    end

    weaponDefaultDropdown:SetScript("OnClick",function(self)
        MenuUtil.CreateContextMenu(self,function(ownerRegion,rootDescription)
            rootDescription:CreateTitle("Default Weapon Eligibility")
            for _,mode in ipairs({"ALL","SAVED"}) do
                local value=mode
                rootDescription:CreateRadio(
                    WGRWeaponModeLabels[value],
                    function() return (WarboundGearRouterDB.routingSettings.weaponMode or "ALL")==value end,
                    function()
                        local oldDefault=WarboundGearRouterDB.routingSettings.weaponMode or "ALL"
                        WarboundGearRouterDB.routingSettings.weaponMode=value
                        -- Existing characters following the old default remain followers.
                        for key,savedMode in pairs(WarboundGearRouterDB.weaponModes) do
                            if savedMode==value then
                                WarboundGearRouterDB.weaponModes[key]=nil
                            elseif savedMode==nil then
                                WarboundGearRouterDB.weaponModes[key]=nil
                            end
                        end
                        WGRUpdateDefaultWeaponDropdown()
                        if frame.UpdateRoster then frame.UpdateRoster() end
                        if frame.UpdateGlobalWeaponOverrideHelp then frame.UpdateGlobalWeaponOverrideHelp() end
                        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
                    end
                )
            end
        end)
    end)
    WGRUpdateDefaultWeaponDropdown()

    local resetWeaponsButton=CreateFrame("Button",nil,routingPanel.routingContent,"UIPanelButtonTemplate")
    resetWeaponsButton:SetPoint("LEFT",weaponDefaultDropdown,"RIGHT",10,0)
    resetWeaponsButton:SetText("Reset All Weapons to Default")
    WGRSizeResetButtonToText(resetWeaponsButton)
    resetWeaponsButton:SetScript("OnClick",function()
        StaticPopup_Show("WGR_CONFIRM_RESET_ALL_WEAPONS",nil,nil,{frame=frame})
    end)

    local weaponDefaultHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    weaponDefaultHelp:SetPoint("TOPLEFT",weaponDefaultLabel,"BOTTOMLEFT",0,-9)
    weaponDefaultHelp:SetWidth(760)
    weaponDefaultHelp:SetJustifyH("LEFT")
    weaponDefaultHelp:SetTextColor(.68,.68,.68)
    weaponDefaultHelp:SetText(
        "Saved Setup only routes weapons matching what you're using."
    )

    -- Global Overrides -------------------------------------------
    local overrideSection=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    overrideSection:SetPoint("TOPLEFT",weaponDefaultHelp,"BOTTOMLEFT",0,-22)
    overrideSection:SetText("Overrides:")

    local rogueOverrideX=78
    local dhOverrideX=390
    local furyOverrideX=650

    local rogueOverrideHelpWidth=270
    local dhOverrideHelpWidth=230
    local furyOverrideHelpWidth=190

    local rogueDaggerCheck=CreateFrame("CheckButton",nil,routingPanel.routingContent,"UICheckButtonTemplate")
    rogueDaggerCheck:SetPoint("LEFT",overrideSection,"LEFT",rogueOverrideX,0)
    rogueDaggerCheck:SetChecked(WarboundGearRouterDB.routingSettings.prioritizeRogueAgilityDaggers==true)
    local rogueDaggerLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    rogueDaggerLabel:SetPoint("LEFT",rogueDaggerCheck,"RIGHT",2,0)
    rogueDaggerLabel:SetWidth(275)
    rogueDaggerLabel:SetJustifyH("LEFT")
    rogueDaggerLabel:SetText("Prioritize Eligible Rogues for Agility Daggers")
    rogueDaggerCheck:SetScript("OnClick",function(self)
        WarboundGearRouterDB.routingSettings.prioritizeRogueAgilityDaggers=self:GetChecked() and true or false
        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
        if frame.UpdateGlobalWeaponOverrideHelp then frame.UpdateGlobalWeaponOverrideHelp() end
    end)

    local rogueOverrideHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    rogueOverrideHelp:SetPoint("TOPLEFT",rogueDaggerCheck,"BOTTOMLEFT",28,-2)
    rogueOverrideHelp:SetWidth(rogueOverrideHelpWidth)
    rogueOverrideHelp:SetJustifyH("LEFT")
    rogueOverrideHelp:SetTextColor(.85,.72,.25)

    local dhGlaiveCheck=CreateFrame("CheckButton",nil,routingPanel.routingContent,"UICheckButtonTemplate")
    dhGlaiveCheck:SetPoint("LEFT",overrideSection,"LEFT",dhOverrideX,0)
    dhGlaiveCheck:SetChecked(WarboundGearRouterDB.routingSettings.preferWarglaivesForDemonHunters==true)
    local dhGlaiveLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    dhGlaiveLabel:SetPoint("LEFT",dhGlaiveCheck,"RIGHT",2,0)
    dhGlaiveLabel:SetWidth(235)
    dhGlaiveLabel:SetJustifyH("LEFT")
    dhGlaiveLabel:SetText("Demon Hunters only get Warglaives")
    dhGlaiveCheck:SetScript("OnClick",function(self)
        WarboundGearRouterDB.routingSettings.preferWarglaivesForDemonHunters=self:GetChecked() and true or false
        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
        if frame.UpdateGlobalWeaponOverrideHelp then frame.UpdateGlobalWeaponOverrideHelp() end
    end)

    local dhOverrideHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    dhOverrideHelp:SetPoint("TOPLEFT",dhGlaiveCheck,"BOTTOMLEFT",28,-2)
    dhOverrideHelp:SetWidth(dhOverrideHelpWidth)
    dhOverrideHelp:SetJustifyH("LEFT")
    dhOverrideHelp:SetTextColor(.85,.72,.25)

    local furyCheck=CreateFrame("CheckButton",nil,routingPanel.routingContent,"UICheckButtonTemplate")
    furyCheck:SetPoint("LEFT",overrideSection,"LEFT",furyOverrideX,0)
    furyCheck:SetChecked(WarboundGearRouterDB.routingSettings.preferDual2HForFury==true)
    local furyLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    furyLabel:SetPoint("LEFT",furyCheck,"RIGHT",2,0)
    furyLabel:SetWidth(195)
    furyLabel:SetJustifyH("LEFT")
    furyLabel:SetText("Fury Warriors only get Dual 2H")
    furyCheck:SetScript("OnClick",function(self)
        WarboundGearRouterDB.routingSettings.preferDual2HForFury=self:GetChecked() and true or false
        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
        if frame.UpdateGlobalWeaponOverrideHelp then frame.UpdateGlobalWeaponOverrideHelp() end
    end)

    local furyOverrideHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    furyOverrideHelp:SetPoint("TOPLEFT",furyCheck,"BOTTOMLEFT",28,-2)
    furyOverrideHelp:SetWidth(furyOverrideHelpWidth)
    furyOverrideHelp:SetJustifyH("LEFT")
    furyOverrideHelp:SetTextColor(.85,.72,.25)

    local function WGRUpdateGlobalWeaponOverrideHelp()
        local function formatNames(names)
            local out={}
            for _,name in ipairs(names or {}) do
                out[#out+1]=WGRDataFormatCharacterDisplayName
                    and WGRDataFormatCharacterDisplayName(name)
                    or name
            end
            return out
        end

        local dh=formatNames(WGRGetGlobalWeaponOverrideNames("DH"))
        local fury=formatNames(WGRGetGlobalWeaponOverrideNames("FURY"))

        rogueOverrideHelp:SetText("")
        dhOverrideHelp:SetText(#dh>0 and ("Custom overrides: "..table.concat(dh, ", ")) or "")
        furyOverrideHelp:SetText(#fury>0 and ("Custom overrides: "..table.concat(fury, ", ")) or "")

        if routingPanel.overrideNotes then
            local maxOverrideHeight=math.max(
                rogueOverrideHelp:GetStringHeight() or 0,
                dhOverrideHelp:GetStringHeight() or 0,
                furyOverrideHelp:GetStringHeight() or 0
            )
            routingPanel.overrideNotes:ClearAllPoints()
            routingPanel.overrideNotes:SetPoint(
                "TOPLEFT",
                overrideSection,
                "BOTTOMLEFT",
                0,
                -(16 + maxOverrideHeight)
            )

            local contentTop=routingPanel.routingContent:GetTop()
            local notesBottom=routingPanel.overrideNotes:GetBottom()
            local viewportHeight=routingPanel.routingScroll:GetHeight() or 0
            if contentTop and notesBottom then
                routingPanel.routingContent:SetHeight(
                    math.max(
                        viewportHeight,
                        contentTop-notesBottom+16
                    )
                )
            end
        end
    end
    frame.UpdateGlobalWeaponOverrideHelp=WGRUpdateGlobalWeaponOverrideHelp
    WGRUpdateGlobalWeaponOverrideHelp()

    routingPanel.overrideNotes =
        routingPanel.routingContent:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )
    routingPanel.overrideNotes:SetPoint(
        "TOPLEFT",
        overrideSection,
        "BOTTOMLEFT",
        0,
        -16
    )
    routingPanel.overrideNotes:SetJustifyH(
        "LEFT"
    )
    routingPanel.overrideNotes:SetJustifyV(
        "TOP"
    )
    routingPanel.overrideNotes:SetWordWrap(
        true
    )
    routingPanel.overrideNotes:SetNonSpaceWrap(
        false
    )
    routingPanel.overrideNotes:SetWidth(
        math.max(
            520,
            (
                routingPanel.routingScroll:GetWidth()
                or 0
            )
            - 18
        )
    )

    routingPanel:HookScript(
        "OnShow",
        function()
            routingPanel.overrideNotes:SetWidth(
                math.max(
                    520,
                    (
                        routingPanel.routingScroll:GetWidth()
                        or 0
                    )
                    - 18
                )
            )
            if frame.UpdateGlobalWeaponOverrideHelp then
                frame.UpdateGlobalWeaponOverrideHelp()
            end
        end
    )
    routingPanel:HookScript(
        "OnSizeChanged",
        function()
            routingPanel.overrideNotes:SetWidth(
                math.max(
                    520,
                    (
                        routingPanel.routingScroll:GetWidth()
                        or 0
                    )
                    - 18
                )
            )
            if frame.UpdateGlobalWeaponOverrideHelp then
                frame.UpdateGlobalWeaponOverrideHelp()
            end
        end
    )

    routingPanel.overrideNotes:SetText(
        "|cff66ccffRogue Agility Daggers:|r When |cffffd100Prioritize Eligible Rogues for Agility Daggers|r is enabled, WBGR reserves Agility daggers for Assassination and Subtlety Rogues before considering other specs that can use them, such as Outlaw Rogue or Survival Hunter.\n\n"
        .. "|cff66ccffDemon Hunters:|r When |cffffd100Demon Hunters only get Warglaives|r is enabled, WBGR restricts Demon Hunters to Warglaives and will not route other compatible one-handed weapons to them. This helps preserve axes, swords, and other weapons for characters that cannot use Warglaives.\n\n"
        .. "|cff66ccffFury Warriors:|r When |cffffd100Fury Warriors only get Dual 2H|r is enabled, WBGR restricts Fury to Dual 2H weapon setups and will not route Dual 1H setups to that character."
    )

    WGRUpdateGlobalWeaponOverrideHelp()

    -- Upgrade Threshold ------------------------------------------
    local thresholdSection=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
    thresholdSection:SetPoint("TOPLEFT",routingPanel.routingContent,"TOPLEFT",0,-1)
    thresholdSection:SetText("")

    local thresholdLabel=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    thresholdLabel:SetPoint("TOPLEFT",routingPanel.routingContent,"TOPLEFT",0,-14)
    thresholdLabel:SetText("Default iLvl Upgrade Threshold:")

    local thresholdDropdown=CreateWGRDropdown(routingPanel.routingContent,110,22)
    thresholdDropdown:SetPoint("LEFT",thresholdLabel,"RIGHT",14,0)

    local function WGRUpdateGlobalThresholdDropdown()
        thresholdDropdown:SetValueText("+"..tostring(WGRGetGlobalUpgradeThreshold()))
    end

    thresholdDropdown:SetScript("OnClick",function(self)
        MenuUtil.CreateContextMenu(self,function(ownerRegion,rootDescription)
            rootDescription:CreateTitle("Default iLvl Upgrade Threshold")
            for _,threshold in ipairs(WGRThresholdChoices) do
                local value=threshold
                rootDescription:CreateRadio(
                    "+"..tostring(value),
                    function() return WGRGetGlobalUpgradeThreshold()==value end,
                    function()
                        WGRSetGlobalUpgradeThreshold(value)
                        WGRUpdateGlobalThresholdDropdown()
                        if frame.UpdateRoster then frame.UpdateRoster() end
                        RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
                    end
                )
            end

            rootDescription:CreateDivider()

            rootDescription:CreateButton(
                "Custom...",
                function()
                    C_Timer.After(
                        0.05,
                        function()
                            frame.ShowCustomThresholdPanel(
                                nil,
                                self,
                                WGRUpdateGlobalThresholdDropdown
                            )
                        end
                    )
                end
            )
        end)
    end)
    WGRUpdateGlobalThresholdDropdown()

    local resetThresholdsButton=CreateFrame("Button",nil,routingPanel.routingContent,"UIPanelButtonTemplate")
    resetThresholdsButton:SetPoint("LEFT",thresholdDropdown,"RIGHT",14,0)
    resetThresholdsButton:SetText("Reset All Thresholds to Default")
    WGRSizeResetButtonToText(resetThresholdsButton)
    resetThresholdsButton:SetScript("OnClick",function()
        StaticPopup_Show("WGR_CONFIRM_RESET_CHARACTER_THRESHOLDS",nil,nil,{frame=frame})
    end)

    local resetThresholdsHelp=routingPanel.routingContent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    resetThresholdsHelp:SetPoint("TOPLEFT",thresholdLabel,"BOTTOMLEFT",0,-8)
    resetThresholdsHelp:SetTextColor(.68,.68,.68)
    resetThresholdsHelp:SetText("Sets the minimum for a priority upgrade. Smaller upgrades may still be routed.")

    -- APPEARANCE
    local appearanceTitle =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    appearanceTitle:SetPoint(
        "TOPLEFT",
        appearancePanel,
        "TOPLEFT",
        0,
        0
    )
    appearanceTitle:SetText("Appearance")
    routingTitle:SetFontObject(
        appearanceTitle:GetFontObject()
    )

    local tooltipLabel =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    tooltipLabel:SetPoint(
        "TOPLEFT",
        appearanceTitle,
        "BOTTOMLEFT",
        0,
        -14
    )
    tooltipLabel:SetText("Tooltip Style:")

    local tooltipNames = {
        DETAILED = "Detailed",
        PROMINENT = "Prominent",
        COMPACT = "Compact",
        MINIMAL = "Minimal",
    }

    local tooltipDropdown =
        CreateWGRDropdown(
            appearancePanel,
            135,
            22
        )

    tooltipDropdown:SetPoint(
        "LEFT",
        tooltipLabel,
        "RIGHT",
        14,
        0
    )

    local tooltipDescriptions = {
        DETAILED =
            "Prominently displays recommendations. Shift + Hover shows routing decisions.",
        PROMINENT =
            "Prominently displays recommendations. Shift + Hover shows alternate destinations.",
        COMPACT =
            "Smaller recommendation display. Shift + Hover shows alternate destinations.",
        MINIMAL =
            "No recommendations on tooltip. Shift + Hover shows alternate destinations.",
    }

    local tooltipDescription =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    tooltipDescription:SetPoint(
        "LEFT",
        tooltipDropdown,
        "RIGHT",
        14,
        0
    )
    tooltipDescription:SetWidth(
        390
    )
    tooltipDescription:SetJustifyH(
        "LEFT"
    )
    tooltipDescription:SetTextColor(
        0.68,
        0.68,
        0.68
    )

    local function WGRUpdateTooltipDropdown()
        local mode =
            WarboundGearRouterDB.interface.tooltipStyle
            or "PROMINENT"

        tooltipDropdown:SetValueText(
            tooltipNames[mode]
            or "Prominent"
        )

        tooltipDescription:SetText(
            tooltipDescriptions[mode]
            or tooltipDescriptions.PROMINENT
        )
    end

    tooltipDropdown:SetScript(
        "OnClick",
        function(self)
            MenuUtil.CreateContextMenu(
                self,
                function(ownerRegion, rootDescription)
                    rootDescription:CreateTitle(
                        "Tooltip Style"
                    )

                    for _, mode
                        in ipairs({
                            "DETAILED",
                            "PROMINENT",
                            "COMPACT",
                            "MINIMAL",
                        })
                    do
                        local value = mode

                        rootDescription:CreateRadio(
                            tooltipNames[value],
                            function()
                                return
                                    WarboundGearRouterDB.interface.tooltipStyle
                                    == value
                            end,
                            function()
                                WarboundGearRouterDB.interface.tooltipStyle =
                                    value
                                WGRUpdateTooltipDropdown()
                            end
                        )
                    end
                end
            )
        end
    )

    WGRUpdateTooltipDropdown()

    local tooltipTip =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    tooltipTip:SetPoint(
        "TOPLEFT",
        tooltipLabel,
        "BOTTOMLEFT",
        0,
        -14
    )
    tooltipTip:SetWidth(
        650
    )
    tooltipTip:SetJustifyH(
        "LEFT"
    )
    tooltipTip:SetTextColor(
        0.68,
        0.68,
        0.68
    )
    tooltipTip:SetText(
        "Tip: Hold Shift while hovering for more information."
    )

    -- Optional Soulbound trinket spec labels live with Tooltip Style. Use
    -- panel fields rather than new parent-function locals because the main
    -- window setup function is already close to Lua's 200-local limit.
    appearancePanel.soulboundTrinketSpecsCheck =
        CreateFrame(
            "CheckButton",
            nil,
            appearancePanel,
            "UICheckButtonTemplate"
        )

    appearancePanel.soulboundTrinketSpecsCheck:SetPoint(
        "TOPLEFT",
        tooltipTip,
        "BOTTOMLEFT",
        -4,
        -8
    )

    appearancePanel.soulboundTrinketSpecsLabel =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    appearancePanel.soulboundTrinketSpecsLabel:SetPoint(
        "LEFT",
        appearancePanel.soulboundTrinketSpecsCheck,
        "RIGHT",
        2,
        0
    )

    appearancePanel.soulboundTrinketSpecsLabel:SetText(
        "Show Trinket Specs on Soulbound Tooltips"
    )

    appearancePanel.soulboundTrinketSpecsCheck:SetChecked(
        WarboundGearRouterDB.interface.showSoulboundTrinketSpecs
        == true
    )

    appearancePanel.soulboundTrinketSpecsCheck:SetScript(
        "OnClick",
        function(self)
            WarboundGearRouterDB.interface.showSoulboundTrinketSpecs =
                self:GetChecked()
                and true
                or false
        end
    )

    local backgroundOpacityLabel =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    backgroundOpacityLabel:SetPoint(
        "TOPLEFT",
        appearancePanel.soulboundTrinketSpecsCheck,
        "BOTTOMLEFT",
        4,
        -18
    )

    backgroundOpacityLabel:SetText(
        "Background Opacity:"
    )

    local backgroundOpacitySlider =
        CreateFrame(
            "Slider",
            nil,
            appearancePanel,
            "OptionsSliderTemplate"
        )

    backgroundOpacitySlider:SetPoint(
        "LEFT",
        backgroundOpacityLabel,
        "RIGHT",
        14,
        0
    )

    backgroundOpacitySlider:SetSize(
        220,
        18
    )

    backgroundOpacitySlider:SetMinMaxValues(
        0,
        100
    )

    backgroundOpacitySlider:SetValueStep(
        1
    )

    backgroundOpacitySlider:SetObeyStepOnDrag(
        true
    )

    backgroundOpacitySlider.Low:SetText(
        "0"
    )

    backgroundOpacitySlider.High:SetText(
        "100"
    )

    backgroundOpacitySlider.Text:SetText(
        ""
    )

    local backgroundOpacityValue =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    backgroundOpacityValue:SetPoint(
        "LEFT",
        backgroundOpacitySlider,
        "RIGHT",
        12,
        0
    )

    local initialOpacity =
        WarboundGearRouterDB.interface.backgroundOpacity
        or 50

    backgroundOpacitySlider:SetValue(
        initialOpacity
    )

    backgroundOpacityValue:SetText(
        tostring(
            math.floor(
                initialOpacity
                + 0.5
            )
        )
        .. "%"
    )

    backgroundOpacitySlider:SetScript(
        "OnValueChanged",
        function(
            self,
            value
        )
            local rounded =
                math.floor(
                    value
                    + 0.5
                )

            WarboundGearRouterDB.interface.backgroundOpacity =
                rounded

            backgroundOpacityValue:SetText(
                tostring(rounded)
                .. "%"
            )

            if frame.WGRApplyBackgroundOpacity then
                frame:WGRApplyBackgroundOpacity()
            end

            if WGRMail
                and WGRMail.frame
                and WGRMail.frame.WGRApplyBackgroundOpacity
            then
                WGRMail.frame:WGRApplyBackgroundOpacity()
            end
        end
    )

    local gearOverlaysLabel =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    gearOverlaysLabel:SetPoint(
        "TOPLEFT",
        backgroundOpacityLabel,
        "BOTTOMLEFT",
        0,
        -34
    )

    gearOverlaysLabel:SetText(
        "Gear Overlays:"
    )

    local overlayCheck =
        CreateFrame(
            "CheckButton",
            nil,
            appearancePanel,
            "UICheckButtonTemplate"
        )

    overlayCheck:SetPoint(
        "LEFT",
        gearOverlaysLabel,
        "RIGHT",
        10,
        0
    )

    local overlayLabel =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    overlayLabel:SetPoint(
        "LEFT",
        overlayCheck,
        "RIGHT",
        2,
        0
    )

    overlayLabel:SetText(
        "Enable"
    )

    overlayCheck:SetChecked(
        WarboundGearRouterDB.interface.gearOverlays
        ~= false
    )

    overlayCheck:SetScript(
        "OnClick",
        function(self)
            WarboundGearRouterDB.interface.gearOverlays =
                self:GetChecked()
                and true
                or false

            if WarboundGearRouterDB.interface.gearOverlays then
                RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
            else
                WGRHideAllGearOverlays()
            end
        end
    )

    local refreshOverlayButton =
        CreateFrame(
            "Button",
            nil,
            appearancePanel,
            "UIPanelButtonTemplate"
        )

    refreshOverlayButton:SetSize(
        155,
        22
    )

    refreshOverlayButton:SetPoint(
        "LEFT",
        overlayLabel,
        "RIGHT",
        18,
        0
    )

    refreshOverlayButton:SetText(
        "Refresh Gear Overlays"
    )

    refreshOverlayButton:SetScript(
        "OnClick",
        function()
            if WGRRoutingIsPaused() then
                print(
                    "|cffffff00WBGR routing is paused.|r Resume routing before refreshing overlays."
                )
                return
            end

            RefreshBagnonCleanupOverlays()
                WGRRefreshGearFinderIfOpen()
        end
    )

    -- Gear overlays currently target Bagnon's item buttons. Keep the user's
    -- saved preference intact if Bagnon is unavailable so overlays return
    -- automatically if Bagnon is enabled again later.
    local bagnonAvailable =
        C_AddOns
        and C_AddOns.IsAddOnLoaded
        and C_AddOns.IsAddOnLoaded(
            "Bagnon"
        )
        or false

    local overlayCompatibilityText =
        appearancePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontDisableSmall"
        )

    overlayCompatibilityText:SetPoint(
        "TOPLEFT",
        gearOverlaysLabel,
        "BOTTOMLEFT",
        0,
        -5
    )

    overlayCompatibilityText:SetText(
        "Requires Bagnon."
    )

    overlayCompatibilityText:SetShown(
        not bagnonAvailable
    )

    if not bagnonAvailable then
        overlayCheck:Disable()
        refreshOverlayButton:Disable()

        overlayLabel:SetTextColor(
            0.50,
            0.50,
            0.50
        )
    end

    local overlayLegend =
        CreateFrame(
            "Frame",
            nil,
            appearancePanel
        )

    overlayLegend:SetPoint(
        "TOPLEFT",
        gearOverlaysLabel,
        "BOTTOMLEFT",
        0,
        bagnonAvailable
            and -8
            or -22
    )

    overlayLegend:SetSize(
        690,
        96
    )

    local function CreateLegendSample(
        parent,
        xOffset,
        yOffset,
        borderR,
        borderG,
        borderB,
        markerType,
        markerR,
        markerG,
        markerB,
        text
    )
        local sample =
            CreateFrame(
                "Frame",
                nil,
                parent,
                "BackdropTemplate"
            )

        sample:SetSize(
            24,
            24
        )

        sample:SetPoint(
            "TOPLEFT",
            parent,
            "TOPLEFT",
            xOffset,
            yOffset
        )

        sample:SetBackdrop({
            bgFile =
                "Interface\\Buttons\\WHITE8X8",
            edgeFile =
                "Interface\\Buttons\\WHITE8X8",
            edgeSize = 2,
        })

        sample:SetBackdropColor(
            0.04,
            0.04,
            0.04,
            0.85
        )

        sample:SetBackdropBorderColor(
            borderR,
            borderG,
            borderB,
            1.00
        )

        if markerType == "EXCLAMATION"
            or markerType == "QUESTION"
        then
            local marker =
                sample:CreateFontString(
                    nil,
                    "OVERLAY",
                    "GameFontNormalLarge"
                )

            marker:SetPoint(
                "CENTER",
                sample,
                "CENTER",
                0,
                0
            )

            marker:SetText(
                markerType == "EXCLAMATION"
                and "!"
                or "?"
            )

            marker:SetTextColor(
                markerR,
                markerG,
                markerB
            )
            marker:SetShadowColor(
                0.00,
                0.00,
                0.00,
                1.00
            )
            marker:SetShadowOffset(
                1,
                -1
            )

        elseif markerType == "ARROW" then
            local shaftShadow =
                sample:CreateTexture(
                    nil,
                    "ARTWORK"
                )
            shaftShadow:SetColorTexture(
                0.00, 0.00, 0.00, 0.95
            )
            shaftShadow:SetSize(
                14,
                5
            )
            shaftShadow:SetPoint(
                "RIGHT",
                sample,
                "RIGHT",
                -3,
                -1
            )

            local shaft =
                sample:CreateTexture(
                    nil,
                    "OVERLAY"
                )

            shaft:SetColorTexture(
                markerR,
                markerG,
                markerB,
                1.00
            )

            shaft:SetSize(
                12,
                3
            )

            shaft:SetPoint(
                "RIGHT",
                sample,
                "RIGHT",
                -4,
                0
            )

            local arrowTop =
                sample:CreateTexture(
                    nil,
                    "OVERLAY"
                )

            arrowTop:SetColorTexture(
                markerR,
                markerG,
                markerB,
                1.00
            )

            arrowTop:SetSize(
                8,
                3
            )

            arrowTop:SetPoint(
                "RIGHT",
                shaft,
                "LEFT",
                3,
                2
            )

            arrowTop:SetRotation(
                math.rad(45)
            )

            local arrowBottom =
                sample:CreateTexture(
                    nil,
                    "OVERLAY"
                )

            arrowBottom:SetColorTexture(
                markerR,
                markerG,
                markerB,
                1.00
            )

            arrowBottom:SetSize(
                8,
                3
            )

            arrowBottom:SetPoint(
                "RIGHT",
                shaft,
                "LEFT",
                3,
                -2
            )

            arrowBottom:SetRotation(
                math.rad(-45)
            )

        elseif markerType == "COIN" then
            local markerShadow =
                sample:CreateTexture(
                    nil,
                    "ARTWORK"
                )

            markerShadow:SetTexture(
                "Interface\\MoneyFrame\\UI-GoldIcon"
            )
            markerShadow:SetVertexColor(
                0.00,
                0.00,
                0.00,
                0.95
            )
            markerShadow:SetSize(
                18,
                18
            )
            markerShadow:SetPoint(
                "CENTER",
                sample,
                "CENTER",
                1,
                -1
            )

            local marker =
                sample:CreateTexture(
                    nil,
                    "OVERLAY"
                )

            marker:SetTexture(
                "Interface\\MoneyFrame\\UI-GoldIcon"
            )
            marker:SetSize(
                16,
                16
            )
            marker:SetPoint(
                "CENTER",
                sample,
                "CENTER",
                0,
                0
            )

        elseif markerType == "CHECK" then
            local markerShadow =
                sample:CreateTexture(
                    nil,
                    "ARTWORK"
                )
            markerShadow:SetTexture(
                "Interface\\Buttons\\UI-CheckBox-Check"
            )
            markerShadow:SetVertexColor(
                0.00, 0.00, 0.00, 0.95
            )
            markerShadow:SetSize(
                22,
                22
            )
            markerShadow:SetPoint(
                "CENTER",
                sample,
                "CENTER",
                1,
                -1
            )

            local marker =
                sample:CreateTexture(
                    nil,
                    "OVERLAY"
                )

            marker:SetTexture(
                "Interface\\Buttons\\UI-CheckBox-Check"
            )

            marker:SetVertexColor(
                markerR,
                markerG,
                markerB,
                1.00
            )

            marker:SetSize(
                20,
                20
            )

            marker:SetPoint(
                "CENTER",
                sample,
                "CENTER",
                0,
                0
            )

            marker:SetBlendMode(
                "ADD"
            )
        end

        local label =
            parent:CreateFontString(
                nil,
                "OVERLAY",
                "GameFontHighlightSmall"
            )

        label:SetPoint(
            "LEFT",
            sample,
            "RIGHT",
            10,
            0
        )

        label:SetWidth(
            265
        )

        label:SetJustifyH(
            "LEFT"
        )

        label:SetText(
            text
        )
    end

    local currentCharacterLegendTitle =
        overlayLegend:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )

    currentCharacterLegendTitle:SetPoint(
        "TOPLEFT",
        overlayLegend,
        "TOPLEFT",
        0,
        0
    )
    currentCharacterLegendTitle:SetText(
        "Current Character"
    )

    local outgoingGearLegendTitle =
        overlayLegend:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalSmall"
        )

    outgoingGearLegendTitle:SetPoint(
        "TOPLEFT",
        overlayLegend,
        "TOPLEFT",
        350,
        0
    )
    outgoingGearLegendTitle:SetText(
        "Outgoing Gear"
    )

    CreateLegendSample(
        overlayLegend,
        0,
        -22,
        1.00, 0.10, 0.85,
        nil,
        1.00, 0.20, 0.90,
        "|cffff33ddMagenta|r = Potential Upgrade"
    )

    CreateLegendSample(
        overlayLegend,
        0,
        -50,
        0.10, 1.00, 0.20,
        nil,
        0.10, 1.00, 0.20,
        "|cff33ff55Green Pulse|r = Locate from Gear Finder"
    )

    CreateLegendSample(
        overlayLegend,
        350,
        -22,
        1.00, 0.00, 0.00,
        "EXCLAMATION",
        1.00, 0.00, 0.00,
        "|cffff3333Red|r = Send Onwards"
    )

    CreateLegendSample(
        overlayLegend,
        350,
        -50,
        0.68, 0.68, 0.68,
        "COIN",
        1.00, 0.82, 0.10,
        "|cffaaaaaaGray|r = Sell / Dispose"
    )

    -- INTERFACE
    local interfaceTitle =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    interfaceTitle:SetPoint(
        "TOPLEFT",
        interfacePanel,
        "TOPLEFT",
        0,
        0
    )
    interfaceTitle:SetText("Interface")

    local minimapCheck =
        CreateFrame(
            "CheckButton",
            nil,
            interfacePanel,
            "UICheckButtonTemplate"
        )

    minimapCheck:SetPoint(
        "TOPLEFT",
        interfaceTitle,
        "BOTTOMLEFT",
        -4,
        -10
    )

    local minimapLabel =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    minimapLabel:SetPoint(
        "LEFT",
        minimapCheck,
        "RIGHT",
        2,
        0
    )

    minimapLabel:SetText(
        "Show Minimap Button"
    )

    minimapCheck:SetChecked(
        WarboundGearRouterDB.minimap.shown
        ~= false
    )

    minimapCheck:SetScript(
        "OnClick",
        function(self)
            WarboundGearRouterDB.minimap.shown =
                self:GetChecked()
                and true
                or false

            if WGRMinimapButton then
                WGRMinimapButton:SetShown(
                    WarboundGearRouterDB.minimap.shown
                )
            end
        end
    )

    local mailReminderCheck =
        CreateFrame(
            "CheckButton",
            nil,
            interfacePanel,
            "UICheckButtonTemplate"
        )

    local mailReminderLabel =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    mailReminderLabel:SetPoint(
        "LEFT",
        mailReminderCheck,
        "RIGHT",
        2,
        0
    )

    mailReminderLabel:SetText(
        "Enable Mail Reminder Popups"
    )

    mailReminderCheck:SetChecked(
        WarboundGearRouterDB.interface.mailReminderPopups
        ~= false
    )

    mailReminderCheck:SetScript(
        "OnClick",
        function(self)
            WarboundGearRouterDB.interface.mailReminderPopups =
                self:GetChecked()
                and true
                or false
        end
    )

    interfacePanel.WGRReturnLastPageCheck =
        CreateFrame(
            "CheckButton",
            nil,
            interfacePanel,
            "UICheckButtonTemplate"
        )

    interfacePanel.WGRReturnLastPageCheck:SetPoint(
        "TOPLEFT",
        minimapCheck,
        "BOTTOMLEFT",
        0,
        -8
    )

    interfacePanel.WGRReturnLastPageLabel =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    interfacePanel.WGRReturnLastPageLabel:SetPoint(
        "LEFT",
        interfacePanel.WGRReturnLastPageCheck,
        "RIGHT",
        2,
        0
    )

    interfacePanel.WGRReturnLastPageLabel:SetText(
        "Return to the Last Page Viewed"
    )

    interfacePanel.WGRReturnLastPageCheck:SetChecked(
        WarboundGearRouterDB.interface.returnToLastPage
        == true
    )

    interfacePanel.WGRReturnLastPageCheck:SetScript(
        "OnClick",
        function(self)
            WarboundGearRouterDB.interface.returnToLastPage =
                self:GetChecked()
                and true
                or false
        end
    )

    mailReminderCheck:SetPoint(
        "TOPLEFT",
        interfacePanel.WGRReturnLastPageCheck,
        "BOTTOMLEFT",
        0,
        -8
    )

    interfacePanel.WGRMailRouterModeLabel =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    interfacePanel.WGRMailRouterModeLabel:SetPoint(
        "TOPLEFT",
        mailReminderCheck,
        "BOTTOMLEFT",
        4,
        -12
    )

    interfacePanel.WGRMailRouterModeLabel:SetText(
        "Mail Router at Mailbox:"
    )

    interfacePanel.WGRMailRouterModeDropdown =
        CreateFrame(
            "Frame",
            nil,
            interfacePanel,
            "UIDropDownMenuTemplate"
        )

    interfacePanel.WGRMailRouterModeDropdown:SetPoint(
        "LEFT",
        interfacePanel.WGRMailRouterModeLabel,
        "RIGHT",
        -7,
        -1
    )

    UIDropDownMenu_SetWidth(
        interfacePanel.WGRMailRouterModeDropdown,
        155
    )

    interfacePanel.WGRMailRouterModeNote =
        interfacePanel:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlightSmall"
        )

    interfacePanel.WGRMailRouterModeNote:SetPoint(
        "TOPLEFT",
        interfacePanel.WGRMailRouterModeLabel,
        "BOTTOMLEFT",
        0,
        -10
    )

    interfacePanel.WGRMailRouterModeNote:SetTextColor(
        0.72,
        0.72,
        0.72
    )

    interfacePanel.WGRMailRouterModeNote:SetText(
        "You can still open Mail Router from the To Do tab or with /wbgr mailrouter."
    )

    interfacePanel.WGRRefreshMailRouterMode =
        function()
            if not WarboundGearRouterDB.interface.mailRouterMailboxMode then
                WarboundGearRouterDB.interface.mailRouterMailboxMode =
                    WarboundGearRouterDB.interface.openMailRouterAutomatically == false
                    and "BUTTON"
                    or "AUTO"
            end

            UIDropDownMenu_SetText(
                interfacePanel.WGRMailRouterModeDropdown,
                WarboundGearRouterDB.interface.mailRouterMailboxMode == "BUTTON"
                    and "Show Button"
                    or (WarboundGearRouterDB.interface.mailRouterMailboxMode == "NONE"
                        and "Do Nothing"
                        or "Open Automatically")
            )

            interfacePanel.WGRMailRouterModeNote:SetShown(
                WarboundGearRouterDB.interface.mailRouterMailboxMode == "NONE"
            )
        end

    UIDropDownMenu_Initialize(
        interfacePanel.WGRMailRouterModeDropdown,
        function()
            for _, entry in ipairs({
                {"AUTO", "Open Automatically"},
                {"BUTTON", "Show Button"},
                {"NONE", "Do Nothing"},
            }) do
                local info = UIDropDownMenu_CreateInfo()
                info.text = entry[2]
                info.checked =
                    WarboundGearRouterDB.interface.mailRouterMailboxMode == entry[1]
                info.func =
                    function()
                        WarboundGearRouterDB.interface.mailRouterMailboxMode = entry[1]
                        WarboundGearRouterDB.interface.openMailRouterAutomatically =
                            entry[1] == "AUTO"
                        interfacePanel.WGRRefreshMailRouterMode()
                        if WGRMailUpdateMailboxRouterButton then
                            WGRMailUpdateMailboxRouterButton()
                        end

                        -- Apply Open Automatically immediately when the user
                        -- changes the preference while a mailbox is already
                        -- open. Replacement mailbox UIs such as TSM do not
                        -- necessarily retrigger Blizzard's normal MAIL_SHOW
                        -- path after the setting changes.
                        if entry[1] == "AUTO"
                            and WGRMail
                            and WGRMail.mailboxOpen
                            and WGRMailOpenRouterManual
                        then
                            WGRMailOpenRouterManual()
                        end
                    end
                UIDropDownMenu_AddButton(info)
            end
        end
    )

    interfacePanel.WGRRefreshMailRouterMode()

    WGRShowSettingsTab(
        activeSettingsTab,
        true
    )

    -- ========================================================
    -- ABOUT PAGE
    -- ========================================================
    local aboutPage =
        CreateFrame(
            "Frame",
            nil,
            frame
        )

    aboutPage:SetAllPoints(
        mailPage
    )

    aboutPage:Hide()

    frame.aboutPage =
        aboutPage

    local aboutTitle =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormalLarge"
        )

    aboutTitle:SetPoint(
        "TOPLEFT",
        aboutPage,
        "TOPLEFT",
        0,
        0
    )

    aboutTitle:SetText(
        "Warbound Gear Router"
    )

    local versionLabel =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    versionLabel:SetPoint(
        "TOPLEFT",
        aboutTitle,
        "BOTTOMLEFT",
        0,
        -10
    )

    versionLabel:SetText(
        "Version"
    )

    local versionValue =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    versionValue:SetPoint(
        "LEFT",
        versionLabel,
        "RIGHT",
        10,
        0
    )

    versionValue:SetText(
        WGRGetAddonMetadata(
            "Version",
            "Unknown"
        )
    )

    local authorLabel =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontNormal"
        )

    authorLabel:SetPoint(
        "TOPLEFT",
        versionLabel,
        "BOTTOMLEFT",
        0,
        -8
    )

    authorLabel:SetText(
        "Author"
    )

    local authorValue =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    authorValue:SetPoint(
        "LEFT",
        authorLabel,
        "RIGHT",
        10,
        0
    )

    authorValue:SetText(
        WGRGetAddonMetadata(
            "Author",
            "Unknown"
        )
    )

    local aboutDescription =
        aboutPage:CreateFontString(
            nil,
            "OVERLAY",
            "GameFontHighlight"
        )

    aboutDescription:SetPoint(
        "TOPLEFT",
        authorLabel,
        "BOTTOMLEFT",
        0,
        -18
    )

    aboutDescription:SetPoint(
        "RIGHT",
        aboutPage,
        "RIGHT",
        -6,
        0
    )

    aboutDescription:SetJustifyH(
        "LEFT"
    )

    aboutDescription:SetText(
        "Route, equip, and manage Warbound gear across your characters using item level to recommend upgrades."
    )

    WGRBuildAboutSubtabs(
        aboutPage,
        aboutDescription
    )

    -- Small, passive entry point on the Version row; never a startup prompt.
    WGRCreateWhatsNewButton(aboutPage, versionValue)

    tabMail:SetScript(
        "OnClick",
        function()
            if frame.customWeaponsPanel then
                frame.customWeaponsPanel:Hide()
            end
            WGRShowMainTab(
                "MAIL"
            )
        end
    )

    tabGearFinder:SetScript(
        "OnClick",
        function()
            if frame.customWeaponsPanel then
                frame.customWeaponsPanel:Hide()
            end
            WGRShowMainTab(
                "GEAR_FINDER"
            )
        end
    )

    tabRoster:SetScript(
        "OnClick",
        function()
            if frame.customWeaponsPanel then
                frame.customWeaponsPanel:Hide()
            end
            WGRShowMainTab(
                "ROSTER"
            )
        end
    )

    tabSettings:SetScript(
        "OnClick",
        function()
            if frame.customWeaponsPanel then
                frame.customWeaponsPanel:Hide()
            end
            WGRShowMainTab(
                "SETTINGS"
            )
        end
    )

    tabAbout:SetScript(
        "OnClick",
        function()
            if frame.customWeaponsPanel then
                frame.customWeaponsPanel:Hide()
            end
            WGRShowMainTab(
                "ABOUT"
            )
        end
    )

    if UISpecialFrames then
        local alreadyRegistered =
            false

        for _, frameName
            in ipairs(
                UISpecialFrames
            )
        do
            if frameName
                == "WGRCheckMailFrame"
            then
                alreadyRegistered =
                    true
                break
            end
        end

        if not alreadyRegistered then
            table.insert(
                UISpecialFrames,
                "WGRCheckMailFrame"
            )
        end
    end

    frame:Hide()

    frame:SetScript(
        "OnShow",
        function()
            C_Timer.After(
                0,
                function()
                    if not frame:IsShown() then
                        return
                    end

                    if WGRRoutingIsPaused
                        and WGRRoutingIsPaused()
                    then
                        if WGRRefreshTodoPage then
                            WGRRefreshTodoPage()
                        end
                    end

                    -- v0.73br: Return-to-last-page selects the preferred page
                    -- while the main frame is still hidden and deliberately
                    -- skips synchronous content refresh. To Do and Gear Finder
                    -- have page-level OnShow owners; Roster does not. Refresh
                    -- Roster once after the parent becomes visible so opening
                    -- WBGR directly on the remembered Roster page cannot show
                    -- headers with an empty row body until a tab switch.
                    if WGRMainActiveTab == "ROSTER"
                        and frame.UpdateRoster
                    then
                        frame.UpdateRoster()
                    end

                    -- v0.73at: normal To Do refresh ownership belongs solely
                    -- to mailPage OnShow. The old main-frame OnShow path issued
                    -- a second refresh request every time WBGR opened on To Do.
                end
            )
        end
    )

    WGRMailTracker.frame =
        frame

    WGRMailUpdateTrackerFrame()

    WGRShowMainTab(
        "MAIL",
        true
    )

    return frame
end

function WGRIsMainWindowShown()
    return
        WGRMailTracker.frame
        and WGRMailTracker.frame:IsShown()
        or false
end

local function WGRShowPreferredOpeningPage(
    frame
)
    local interface =
        WarboundGearRouterDB
        and WarboundGearRouterDB.interface

    if not interface
        or interface.returnToLastPage ~= true
    then
        WGRShowMainTab(
            "MAIL",
            true
        )
        return
    end

    local mainTab =
        interface.lastMainTab

    if mainTab ~= "MAIL"
        and mainTab ~= "GEAR_FINDER"
        and mainTab ~= "ROSTER"
        and mainTab ~= "SETTINGS"
        and mainTab ~= "ABOUT"
    then
        mainTab =
            "MAIL"
    end

    WGRShowMainTab(
        mainTab,
        true,
        not frame:IsShown()
    )

    if mainTab == "GEAR_FINDER"
        and frame
        and frame.ShowGearFinderView
    then
        local view =
            interface.lastGearFinderView
            or "RECOMMENDATIONS"

        if view ~= "RECOMMENDATIONS"
            and view ~= "GATHER"
            and view ~= "SEARCH"
            and view ~= "CLEANUP"
        then
            view =
                "RECOMMENDATIONS"
        end

        frame.ShowGearFinderView(
            view,
            true,
            not frame:IsShown()
        )
    elseif mainTab == "SETTINGS"
        and frame
        and frame.ShowSettingsTab
    then
        local settingsTab =
            interface.lastSettingsTab
            or "ELIGIBLE"

        if settingsTab ~= "ELIGIBLE"
            and settingsTab ~= "ROUTING"
            and settingsTab ~= "APPEARANCE"
            and settingsTab ~= "INTERFACE"
        then
            settingsTab =
                "ELIGIBLE"
        end

        frame.ShowSettingsTab(
            settingsTab,
            true
        )
    elseif mainTab == "ABOUT"
        and frame
        and frame.aboutPage
        and frame.aboutPage.ShowSubtab
    then
        local aboutTab =
            interface.lastAboutTab
            or "GETTING_STARTED"

        if aboutTab ~= "COMMANDS"
            and aboutTab ~= "GEAR"
            and aboutTab ~= "ROUTING_HELP"
            and aboutTab ~= "GETTING_STARTED"
            and aboutTab ~= "FAQ"
            and aboutTab ~= "WHATS_NEW"
        then
            aboutTab =
                "GETTING_STARTED"
        end

        frame.aboutPage.ShowSubtab(
            aboutTab,
            true
        )
    end
end

function WGRRefreshRosterIfOpen()
    local perfStart = WGRPerfNow and WGRPerfNow() or 0
    local frame =
        WGRMailTracker.frame

    if not frame
        or not frame:IsShown()
        or not frame.rosterPage
        or not frame.rosterPage:IsVisible()
        or not frame.UpdateRoster
    then
        return
    end

    frame.UpdateRoster()

    if perfStart > 0 and WGRPerfNow and WGRPerfRecord then
        WGRPerfRecord(
            "roster_refresh",
            WGRPerfNow() - perfStart
        )
    end
end

function WGRMailShowTracker(forceTodo)
    local frame =
        WGRMailCreateTrackerFrame()

    if forceTodo == true then
        WGRShowMainTab(
            "MAIL"
        )
    else
        WGRShowPreferredOpeningPage(
            frame
        )
    end

    frame:Show()
end

function WGRToggleMainWindow()
    local frame =
        WGRMailCreateTrackerFrame()

    if frame:IsShown() then
        frame:Hide()
    else
        WGRShowPreferredOpeningPage(
            frame
        )

        frame:Show()
    end
end

function WGROpenSettingsWindow()
    local frame =
        WGRMailCreateTrackerFrame()

    WGRShowMainTab(
        "SETTINGS"
    )

    if frame
        and frame.ShowSettingsTab
    then
        local interface =
            WarboundGearRouterDB
            and WarboundGearRouterDB.interface

        local settingsTab =
            interface
            and interface.lastSettingsTab
            or "ELIGIBLE"

        if settingsTab ~= "ELIGIBLE"
            and settingsTab ~= "ROUTING"
            and settingsTab ~= "APPEARANCE"
            and settingsTab ~= "INTERFACE"
        then
            settingsTab =
                "ELIGIBLE"
        end

        frame.ShowSettingsTab(
            settingsTab,
            true
        )
    end

    frame:Show()
end
