-- Saved routing priority, roster membership, ignore/remove state,
-- priority backup/restore, and armor/trinket priority helpers.

-- ============================================================
-- SAVED ROUTING PRIORITY
-- ============================================================

local armorTypeByClassID = {
    [1] = "Plate",       -- Warrior
    [2] = "Plate",       -- Paladin
    [3] = "Mail",        -- Hunter
    [4] = "Leather",     -- Rogue
    [5] = "Cloth",       -- Priest
    [6] = "Plate",       -- Death Knight
    [7] = "Mail",        -- Shaman
    [8] = "Cloth",       -- Mage
    [9] = "Cloth",       -- Warlock
    [10] = "Leather",    -- Monk
    [11] = "Leather",    -- Druid
    [12] = "Leather",    -- Demon Hunter
    [13] = "Mail",       -- Evoker
}

function WGRCopyList(
    source
)
    local copy = {}

    for _, value
        in ipairs(
            source
            or {}
        )
    do
        copy[#copy + 1] =
            value
    end

    return copy
end

local function WGRDiscoverCharacterNames()
    local names = {}
    local seen = {}

    if WGRDataProviderHas("GetCharacters")
        and WGRDataProviderHas("GetCharacterName")
    then
        local characters =
            WGRDataGetAccountCharacters
            and WGRDataGetAccountCharacters()
            or WGRDataGetCharacters()
            or {}

        for _, character
            in pairs(
                characters
            )
        do
            local name =
                WGRDataGetCharacterRoutingIdentity
                and WGRDataGetCharacterRoutingIdentity(character)
                or WGRDataGetCharacterName(
                    character
                )

            if name
                and name ~= ""
            then
                local key =
                    string.lower(
                        name
                    )

                if not seen[key] then
                    seen[key] =
                        true

                    names[#names + 1] =
                        name
                end
            end
        end
    end

    table.sort(
        names,
        function(a, b)
            return string.lower(a)
                < string.lower(b)
        end
    )

    return names
end

local function WGRBuildInitialRoutingPriority()
    local discovered =
        WGRDiscoverCharacterNames()

    if #discovered > 0 then
        return discovered
    end

    local currentPlayer =
        UnitName(
            "player"
        )

    if currentPlayer
        and currentPlayer ~= ""
    then
        return {
            currentPlayer,
        }
    end

    return {}
end


-- Stable identity helpers used by roster/remove state.  A character may be
-- referenced by a legacy short name or a canonical Name-Realm identity, but
-- comparisons here must always collapse to the same resolved character.
local function WGRRoutingIdentityKey(identity)
    if identity == nil then return nil end

    local canonical =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(identity)
        or identity

    if canonical == nil or tostring(canonical) == "" then return nil end
    return string.lower(tostring(canonical))
end

local function WGRRemoveIdentityFromPriorityList(list, identity)
    if type(list) ~= "table" then return nil, false end

    local targetKey = WGRRoutingIdentityKey(identity)
    if not targetKey then return nil, false end

    local firstIndex = nil
    local changed = false
    for index = #list, 1, -1 do
        if WGRRoutingIdentityKey(list[index]) == targetKey then
            firstIndex = index
            table.remove(list, index)
            changed = true
        end
    end

    return firstIndex, changed
end

local function WGRClearRemovedAliasesForIdentity(identity)
    if type(WarboundGearRouterDB) ~= "table"
        or type(WarboundGearRouterDB.removedCharacters) ~= "table"
    then
        return false
    end

    local targetKey = WGRRoutingIdentityKey(identity)
    if not targetKey then return false end

    local changed = false
    for stateKey, record in pairs(WarboundGearRouterDB.removedCharacters) do
        local sourceIdentity = stateKey
        if type(record) == "table" then
            sourceIdentity = record.identity or record.name or stateKey
        end

        if WGRRoutingIdentityKey(sourceIdentity) == targetKey then
            WarboundGearRouterDB.removedCharacters[stateKey] = nil
            changed = true
        end
    end

    return changed
end

-- Cross-module removed-character check. Other modules intentionally call this.
WGRIsCharacterRemoved = nil

local function WGRNormalizeRoutingPriority(
    list
)
    local normalized = {}
    local seen = {}

    -- Preserve every saved character name. DataStore can be partially
    -- populated during login/reload, so a temporarily missing character
    -- must never be deleted from the user's saved routing order.
    for _, name
        in ipairs(
            list
            or {}
        )
    do
        if name
            and tostring(name) ~= ""
        then
            local rawName =
                tostring(name)

            local cleanName =
                WGRDataCanonicalizeRoutingIdentity
                and WGRDataCanonicalizeRoutingIdentity(rawName)
                or rawName

            local key =
                string.lower(
                    cleanName
                )

            local ambiguousLegacy =
                WGRDataIsAmbiguousLegacyName
                and WGRDataIsAmbiguousLegacyName(rawName)

            -- A bare legacy name shared by multiple realms has no stable
            -- identity. Drop that stale alias and let discovery append the
            -- exact Name-Realm records instead of allowing the alias to change
            -- meaning when the player changes realms.
            if not ambiguousLegacy
                and not seen[key]
                and not WGRIsCharacterRemoved(
                    cleanName
                )
            then
                normalized[#normalized + 1] =
                    cleanName

                seen[key] =
                    true
            end
        end
    end

    -- Append newly discovered characters without disturbing existing order.
    for _, name
        in ipairs(
            WGRDiscoverCharacterNames()
        )
    do
        local key =
            string.lower(
                name
            )

        if not seen[key]
            and not WGRIsCharacterRemoved(
                name
            )
        then
            normalized[#normalized + 1] =
                name

            seen[key] =
                true
        end
    end

    return normalized
end

-- Cross-module forward declaration.
GetRoutingPriority = nil
function WGRIsCharacterIgnored(characterName)
    InitializeDatabase()

    if not characterName then
        return false
    end

    local canonical =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(characterName)
        or characterName

    local stateIdentity =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(canonical)
        or canonical

    if WarboundGearRouterDB.ignoredCharacters[
        string.lower(stateIdentity)
    ] == true
    then
        return true
    end

    local legacy =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil

    return legacy ~= nil
        and WarboundGearRouterDB.ignoredCharacters[
            string.lower(legacy)
        ] == true
        or false
end


function WGRSetCharacterIgnored(characterName, ignored)
    InitializeDatabase()

    if not characterName then
        return
    end

    local canonical =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(characterName)
        or characterName

    local stateIdentity =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(canonical)
        or canonical

    local key = string.lower(stateIdentity)
    local legacy =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil

    if ignored then
        WarboundGearRouterDB.ignoredCharacters[key] = true
        -- A unique legacy short-name flag is safe to retire once the user
        -- explicitly changes this character. Duplicate names use exact state
        -- identity and never consume an ambiguous short-name flag.
        if legacy and string.lower(legacy) ~= key then
            WarboundGearRouterDB.ignoredCharacters[string.lower(legacy)] = nil
        end
    else
        WarboundGearRouterDB.ignoredCharacters[key] = nil
        if legacy then
            WarboundGearRouterDB.ignoredCharacters[string.lower(legacy)] = nil
        end
    end
end



WGRIsCharacterRemoved = function(characterName)
    InitializeDatabase()

    if not characterName then
        return false
    end

    local canonical =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(characterName)
        or characterName

    local stateIdentity =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(canonical)
        or canonical

    if WarboundGearRouterDB.removedCharacters[
        string.lower(stateIdentity)
    ] ~= nil
    then
        return true
    end

    local legacy =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil

    return legacy ~= nil
        and WarboundGearRouterDB.removedCharacters[
            string.lower(legacy)
        ] ~= nil
        or false
end


function WGRGetRemovedCharacters()
    InitializeDatabase()

    local removed = {}

    for stateKey, record
        in pairs(
            WarboundGearRouterDB.removedCharacters
        )
    do
        if record
            and record.name
        then
            local view = {}
            if type(record) == "table" then
                for key, value in pairs(record) do
                    view[key] = value
                end
            end
            view._stateKey = stateKey
            table.insert(
                removed,
                view
            )
        end
    end

    table.sort(
        removed,
        function(a, b)
            local aIndex =
                tonumber(a.previousIndex)
                or 999999

            local bIndex =
                tonumber(b.previousIndex)
                or 999999

            if aIndex == bIndex then
                return
                    string.lower(a.name)
                    < string.lower(b.name)
            end

            return aIndex < bIndex
        end
    )

    return removed
end

function WGRRemoveCharacter(characterName)
    InitializeDatabase()

    if not characterName
        or characterName == ""
    then
        return false
    end

    local canonicalName =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(characterName)
        or characterName

    local stateIdentity =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(canonicalName)
        or canonicalName

    local stateKey = string.lower(stateIdentity)
    local routingKey = string.lower(canonicalName)

    local alreadyRemoved =
        WGRIsCharacterRemoved(canonicalName)

    local priority =
        WarboundGearRouterDB.routingPriority
        or GetRoutingPriority()

    -- Always purge the character from the active priority first, even if an
    -- older/stale Removed record already exists.  This makes Remove idempotent
    -- and self-heals the impossible Active + Removed state seen live in 0.73al.
    local previousIndex = nil
    local removedFromPriority = false
    previousIndex, removedFromPriority =
        WGRRemoveIdentityFromPriorityList(
            priority,
            canonicalName
        )

    if alreadyRemoved then
        -- If the state already exists, the important work was reconciling the
        -- active priority.  Do not overwrite its original previousIndex/time.
        return removedFromPriority or true
    end

    WarboundGearRouterDB.removedCharacters[stateKey] = {
        name = stateIdentity,
        identity = stateIdentity,
        previousIndex = previousIndex,
        wasIgnored =
            WGRIsCharacterIgnored(canonicalName),
        removedAt = time(),
    }

    -- Storage Cleanup must also forget this character's historical Bags/PBK.
    -- Keep the account's shared Warbank snapshot untouched.
    if WGRStorageCleanupForgetRemovedCharacter then
        WGRStorageCleanupForgetRemovedCharacter(characterName)
    end

    -- Removed characters and their personal Bags/Bank are outside WBGR.
    -- Purge any cached held-gear snapshot immediately.
    if WarboundGearRouterDB.heldGearSnapshots then
        WarboundGearRouterDB.heldGearSnapshots[routingKey] = nil
    end

    if WarboundGearRouterDB.mailGearTracking then
        WarboundGearRouterDB.mailGearTracking[routingKey] = nil
    end

    if WGRNotifyGearSearchChanged then
        WGRNotifyGearSearchChanged()
    end

    if WarboundGearRouterDB.ownedWeaponComponents then
        WarboundGearRouterDB.ownedWeaponComponents[routingKey] = nil
    end

    if WarboundGearRouterDB.ownedTrinketComponents then
        WarboundGearRouterDB.ownedTrinketComponents[routingKey] = nil
    end

    WarboundGearRouterDB.ignoredCharacters[stateKey] =
        nil

    local legacyIgnored =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonicalName)
        or nil
    if legacyIgnored then
        WarboundGearRouterDB.ignoredCharacters[string.lower(legacyIgnored)] = nil
    end

    if WarboundGearRouterDB.characterOverrides then
        -- Preserve character overrides while removed. They will become
        -- active again if the character is restored.
    end

    return true
end

function WGRRestoreRemovedCharacter(characterName, explicitStateKey)
    InitializeDatabase()

    if not characterName
        or characterName == ""
    then
        return false
    end

    local canonicalName =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(characterName)
        or characterName

    local stateIdentity =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(canonicalName)
        or canonicalName

    local key = explicitStateKey
        and string.lower(tostring(explicitStateKey))
        or string.lower(stateIdentity)

    local record =
        WarboundGearRouterDB.removedCharacters[key]
    local recordWasLegacy = false

    -- Existing cross-realm test databases may contain a pre-identity bare-name
    -- Removed record (for example "candavin") after the name became duplicated.
    -- That record cannot be assigned safely to either realm. An explicit Restore
    -- clears the legacy state without guessing, then normal discovery re-adds
    -- the exact duplicate identities.
    if record
        and WGRDataIsAmbiguousLegacyName
        and WGRDataIsAmbiguousLegacyName(
            type(record) == "table" and (record.name or characterName) or characterName
        )
    then
        WarboundGearRouterDB.removedCharacters[key] = nil
        local priority = WarboundGearRouterDB.routingPriority or GetRoutingPriority()
        WarboundGearRouterDB.routingPriority = WGRNormalizeRoutingPriority(priority)
        return true
    end

    if not record and not explicitStateKey and WGRDataGetLegacyStateName then
        local legacy = WGRDataGetLegacyStateName(canonicalName)
        if legacy then
            local legacyKey = string.lower(legacy)
            record = WarboundGearRouterDB.removedCharacters[legacyKey]
            if record then
                recordWasLegacy = legacyKey ~= key
                WarboundGearRouterDB.removedCharacters[legacyKey] = nil
            end
        end
    end

    if not record then
        return false
    end

    local restoreIdentity =
        type(record) == "table"
        and (record.identity or record.name)
        or stateIdentity

    local restoreName =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(restoreIdentity)
        or canonicalName

    local priority =
        WarboundGearRouterDB.routingPriority
        or GetRoutingPriority()

    for _, name
        in ipairs(priority)
    do
        if WGRRoutingIdentityKey(name) == WGRRoutingIdentityKey(restoreName) then
            -- The character is already active. Clear every legacy/canonical
            -- Removed alias that resolves to this same character so the UI
            -- cannot continue to show a second Removed copy.
            WGRClearRemovedAliasesForIdentity(restoreName)
            return true
        end
    end

    local targetIndex =
        tonumber(
            type(record) == "table" and record.previousIndex or nil
        )
        or (#priority + 1)

    targetIndex =
        math.max(
            1,
            math.min(
                targetIndex,
                #priority + 1
            )
        )

    table.insert(
        priority,
        targetIndex,
        recordWasLegacy
            and canonicalName
            or restoreName
            or canonicalName
    )

    if type(record) == "table" and record.wasIgnored then
        local ignoredStateIdentity =
            WGRDataGetStateIdentity
            and WGRDataGetStateIdentity(restoreName)
            or restoreName
        WarboundGearRouterDB.ignoredCharacters[
            string.lower(ignoredStateIdentity)
        ] = true
    end

    WGRClearRemovedAliasesForIdentity(restoreName)

    return true
end


function GetActiveRoutingPriority()
    local active = {}

    for _, characterName in ipairs(GetRoutingPriority()) do
        if not WGRIsCharacterIgnored(characterName)
            and not WGRIsCharacterRemoved(characterName)
        then
            active[#active + 1] = characterName
        end
    end

    return active
end


function WGRGetTrinketRoutingPriority(
    itemLink
)
    local basePriority =
        GetActiveRoutingPriority()

    local specSet,
          specCount =
        WGRGetItemSpecSet(
            itemLink
        )

    -- Conservative fallback: if Blizzard does not expose spec data for
    -- this item, preserve WGR's previous trinket-routing behavior.
    if not specSet
        or specCount == 0
    then
        return basePriority
    end

    local filtered = {}

    for _, characterName
        in ipairs(
            basePriority
        )
    do
        local character =
            FindCharacterByName(
                characterName
            )

        if character
            and WGRCharacterMatchesItemSpecs(
                characterName,
                character,
                specSet
            )
        then
            filtered[
                #filtered + 1
            ] =
                characterName
        end
    end

    return filtered
end


local WGRRoutingPriorityInitialized =
    false

local WGRRoutingPriorityDiscoveryScheduled =
    false

function WGRRefreshRoutingPriorityDiscovery()
    InitializeDatabase()

    if not WarboundGearRouterDB.routingPriority
        or #WarboundGearRouterDB.routingPriority == 0
    then
        WarboundGearRouterDB.routingPriority =
            WGRBuildInitialRoutingPriority()
    else
        WarboundGearRouterDB.routingPriority =
            WGRNormalizeRoutingPriority(
                WarboundGearRouterDB.routingPriority
            )
    end

    WGRRoutingPriorityInitialized =
        true

    return
        WarboundGearRouterDB.routingPriority
end

local function WGRScheduleRoutingPriorityDiscovery()
    if WGRRoutingPriorityDiscoveryScheduled then
        return
    end

    WGRRoutingPriorityDiscoveryScheduled =
        true

    -- DataStore can finish populating after WGR's first routing read.
    -- Reconcile a few times during startup, then ordinary reads remain cheap.
    for _, delay
        in ipairs(
            {
                1.0,
                3.0,
                6.0,
            }
        )
    do
        C_Timer.After(
            delay,
            function()
                WGRRefreshRoutingPriorityDiscovery()
            end
        )
    end
end

GetRoutingPriority = function()
    InitializeDatabase()

    if not WGRRoutingPriorityInitialized
        or not WarboundGearRouterDB.routingPriority
        or #WarboundGearRouterDB.routingPriority == 0
    then
        WGRRefreshRoutingPriorityDiscovery()
        WGRScheduleRoutingPriorityDiscovery()
    end

    -- Hot path: return the already-normalized saved order directly.
    -- Discovery/normalization is intentionally not repeated for every item.
    return
        WarboundGearRouterDB.routingPriority
end

function WGRPriorityListsEqual(
    a,
    b
)
    if type(a) ~= "table"
        or type(b) ~= "table"
        or #a ~= #b
    then
        return false
    end

    for index = 1, #a do
        if tostring(a[index])
            ~= tostring(b[index])
        then
            return false
        end
    end

    return true
end

function WGRSavePriorityBackup(
    reason
)
    InitializeDatabase()

    local current =
        GetRoutingPriority()

    if not current
        or #current == 0
    then
        return false
    end

    WarboundGearRouterDB.priorityBackup = {
        priority =
            WGRCopyList(
                current
            ),
        timestamp =
            time(),
        reason =
            reason
            or "Manual safety snapshot",
    }

    return true
end

function WGRHasPriorityBackup()
    InitializeDatabase()

    local backup =
        WarboundGearRouterDB.priorityBackup

    return
        type(backup) == "table"
        and type(backup.priority) == "table"
        and #backup.priority > 0
end

function WGRRestorePriorityBackup()
    InitializeDatabase()

    if not WGRHasPriorityBackup() then
        return false
    end

    local backup =
        WarboundGearRouterDB.priorityBackup

    local current =
        WGRCopyList(
            GetRoutingPriority()
        )

    local restored =
        WGRNormalizeRoutingPriority(
            backup.priority
        )

    if not restored
        or #restored == 0
    then
        return false
    end

    WarboundGearRouterDB.routingPriority =
        restored

    -- Swap current and previous so Restore can act as a one-level
    -- undo/redo safety net.
    WarboundGearRouterDB.priorityBackup = {
        priority =
            current,
        timestamp =
            time(),
        reason =
            "Priority before restore",
    }

    return true
end

function WGRPriorityBackupDescription()
    if not WGRHasPriorityBackup() then
        return "No priority backup available."
    end

    local backup =
        WarboundGearRouterDB.priorityBackup

    local reason =
        backup.reason
        or "Priority snapshot"

    return reason
end

function WGRGetRosterInsertSlot(
    rosterContent,
    rowCount
)
    if not rosterContent
        or not rowCount
        or rowCount <= 0
    then
        return nil
    end

    local scale =
        rosterContent:GetEffectiveScale()
        or 1

    local _, cursorY =
        GetCursorPosition()

    cursorY =
        cursorY / scale

    local top =
        rosterContent:GetTop()

    if not top then
        return nil
    end

    local rowHeight = 34
    local offset =
        top - cursorY

    -- rowCount + 1 insertion slots: before first row, between rows,
    -- and after the final row. Rounding chooses the nearest boundary.
    local slot =
        math.floor(
            (offset / rowHeight)
            + 0.5
        ) + 1

    if slot < 1 then
        slot = 1
    elseif slot > rowCount + 1 then
        slot = rowCount + 1
    end

    return slot
end

function WGRMovePriorityToSlot(
    characterName,
    insertSlot
)
    if not characterName
        or not insertSlot
    then
        return false
    end

    local priority =
        GetRoutingPriority()

    local sourceKey =
        string.lower(
            characterName
        )

    local sourceIndex = nil

    for index, name
        in ipairs(priority)
    do
        if string.lower(name)
            == sourceKey
        then
            sourceIndex =
                index
            break
        end
    end

    if not sourceIndex then
        return false
    end

    local movedName =
        table.remove(
            priority,
            sourceIndex
        )

    local adjustedSlot =
        insertSlot

    if sourceIndex < insertSlot then
        adjustedSlot =
            adjustedSlot - 1
    end

    adjustedSlot =
        math.max(
            1,
            math.min(
                adjustedSlot,
                #priority + 1
            )
        )

    table.insert(
        priority,
        adjustedSlot,
        movedName
    )

    return true
end

function WGRMovePriority(
    characterName,
    direction
)
    local priority =
        GetRoutingPriority()

    local wanted =
        string.lower(
            characterName
            or ""
        )

    local index = nil

    for i, name
        in ipairs(priority)
    do
        if string.lower(name)
            == wanted
        then
            index = i
            break
        end
    end

    if not index then
        return false
    end

    local target =
        index + direction

    if target < 1
        or target > #priority
    then
        return false
    end

    priority[index],
    priority[target] =
        priority[target],
        priority[index]

    return true
end

function GetArmorPriorityList(
    armorType
)
    if armorType ~= "Plate"
        and armorType ~= "Mail"
        and armorType ~= "Leather"
        and armorType ~= "Cloth"
    then
        return nil
    end

    local result = {}

    for _, characterName
        in ipairs(
            GetActiveRoutingPriority()
        )
    do
        local character =
            FindCharacterByName(
                characterName
            )

        local classID =
            GetCharacterClassID(
                characterName,
                character
            )

        if classID
            and armorTypeByClassID[
                classID
            ] == armorType
        then
            result[#result + 1] =
                characterName
        end
    end

    return result
end


function PrintSpecs()
    InitializeDatabase()

    print(
        "|cff00ff00Warbound Gear Router - Remembered Specs|r"
    )

    local known = 0
    local unknown = 0

    for _, characterName
        in ipairs(GetActiveRoutingPriority())
    do
        local character =
            FindCharacterByName(characterName)

        local level = nil

        if character
            and WGRDataProviderHas("GetCharacterLevel")
        then
            level =
                WGRDataGetCharacterLevel(character)
        end

        local stored =
            GetRememberedSpec
            and GetRememberedSpec(
                characterName
            )
            or nil

        if stored then
            known = known + 1

            print(string.format(
                "%s - |cff00ff00%s|r%s",
                characterName,
                stored.specName or "Unknown",
                level and
                    string.format(
                        " - Level %d",
                        level
                    )
                    or ""
            ))
        else
            unknown = unknown + 1

            print(string.format(
                "%s - |cff777777spec not recorded yet|r%s",
                characterName,
                level and
                    string.format(
                        " - Level %d",
                        level
                    )
                    or ""
            ))
        end
    end

    print(string.format(
        "|cff00ff00Known specs: %d|r  |cffaaaaaaUnknown: %d|r",
        known,
        unknown
    ))
end
