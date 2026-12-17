-- Native WBGR character-data database.
--
-- v0.73bu keeps native-runtime isolation and makes played-time discovery cooperative:
--   * a valid live current-character snapshot is sufficient to activate the
--     native provider even when DataStore is not installed;
--   * missing playtime is learned once from Blizzard TIME_PLAYED_MSG, then
--     maintained natively by session accumulation/checkpoints;
--   * DataStore remains an optional one-time migration/reference source when
--     present, and normal runtime reads stay native after bootstrap;
--   * existing native account records remain available without DataStore;
--   * newly encountered characters are learned from Blizzard live APIs.
--
-- The mature routing engine continues to consume only the provider seam.

local WGR_NATIVE_DATA_SCHEMA_VERSION = 2
local WGR_NATIVE_LIVE_FIELDS_VERSION = 1
local WGR_NATIVE_DATASTORE_MIGRATION_VERSION = 1
local WGR_NATIVE_EQUIPMENT_FIRST_SLOT = 1
local WGR_NATIVE_EQUIPMENT_LAST_SLOT = 19
local WGR_NATIVE_PLAYTIME_CHECKPOINT_SECONDS = 300
local WGR_NATIVE_PLAYTIME_REQUEST_DELAY = 5.00

-- Session-only state. The exact baseline is persisted in native character data;
-- this local clock lets WBGR keep it advancing without re-requesting /played on
-- every login. A short login grace window lets another addon supply TIME_PLAYED_MSG
-- first, avoiding duplicate standard /played output when possible.
local WGRNativePlaytimeSession = {
    key = nil,
    lastCheckpoint = nil,
    requestPending = false,
    requestedKey = nil,
}

local function WGRNativeNow()
    if type(time) == "function" then
        return time()
    end

    if os and type(os.time) == "function" then
        return os.time()
    end

    return 0
end

local function WGRNativeSafeCall(func, ...)
    if type(func) ~= "function" then
        return false, nil
    end

    return pcall(func, ...)
end

function WGRNativeCanonicalIdentity(name, realm)
    name = tostring(name or "")
    realm = tostring(realm or "")

    if name == "" or realm == "" then
        return nil, nil
    end

    local identity = name .. "-" .. realm
    return identity, string.lower(identity)
end

function WGRNativeDataEnsureDatabase()
    InitializeDatabase()

    local native = WarboundGearRouterDB.nativeData
    if type(native) ~= "table" then
        native = {}
        WarboundGearRouterDB.nativeData = native
    end

    native.schemaVersion = WGR_NATIVE_DATA_SCHEMA_VERSION
    native.mode = "SHADOW"
    native.characters = type(native.characters) == "table"
        and native.characters
        or {}

    native.import = type(native.import) == "table"
        and native.import
        or {}

    native.migration = type(native.migration) == "table"
        and native.migration
        or {}

    -- Builds before v0.73bt did not persist a migration version and could
    -- overwrite import.status with provider_unavailable on a later standalone
    -- login. Preserve evidence of an earlier clean DataStore import so upgraded
    -- users do not re-import their entire account every login merely because
    -- DataStore remains installed.
    if native.migration.dataStoreImportVersion == nil then
        local historicalComplete =
            tonumber(native.import.serial or 0) > 0
            and tonumber(native.import.finishedAt or 0) > 0
            and tonumber(native.import.errorCount or 0) == 0

        if historicalComplete then
            native.migration.dataStoreImportVersion =
                WGR_NATIVE_DATASTORE_MIGRATION_VERSION
        else
            native.migration.dataStoreImportVersion = 0
        end
    end

    native.parity = type(native.parity) == "table"
        and native.parity
        or {}

    return native
end

local function WGRNativeCurrentRealm()
    if type(GetRealmName) == "function" then
        local realm = GetRealmName()
        if realm and realm ~= "" then
            return realm
        end
    end

    if type(GetNormalizedRealmName) == "function" then
        local realm = GetNormalizedRealmName()
        if realm and realm ~= "" then
            return realm
        end
    end

    return nil
end

local function WGRNativeBuildImportQueue()
    local queue = {}
    local realms = nil
    local realmMode = "datastore"

    if WGRDataProviderHas("GetRealms") then
        local ok, result = WGRNativeSafeCall(WGRDataGetRealms)
        if ok and type(result) == "table" then
            realms = result
        end
    end

    if type(realms) ~= "table" or not next(realms) then
        local currentRealm = WGRNativeCurrentRealm()
        if not currentRealm then
            return queue, 0, "unavailable"
        end

        realms = { [currentRealm] = true }
        realmMode = "current_realm_fallback"
    end

    local realmNames = {}
    for realm in pairs(realms) do
        if type(realm) == "string" and realm ~= "" then
            realmNames[#realmNames + 1] = realm
        end
    end
    table.sort(realmNames)

    for _, realm in ipairs(realmNames) do
        local ok, characters = WGRNativeSafeCall(
            WGRDataGetCharacters,
            realm
        )

        if ok and type(characters) == "table" then
            local names = {}
            for name in pairs(characters) do
                names[#names + 1] = tostring(name)
            end
            table.sort(names)

            for _, name in ipairs(names) do
                queue[#queue + 1] = {
                    realm = realm,
                    name = name,
                    character = characters[name],
                }
            end
        end
    end

    return queue, #realmNames, realmMode
end

local WGRNativeMarkDuplicateNames

local function WGRNativeRecordHasLiveAuthority(record)
    return type(record) == "table"
        and tonumber(record.liveFieldsVersion) == WGR_NATIVE_LIVE_FIELDS_VERSION
        and tonumber(record.lastLiveSnapshot) ~= nil
end

local function WGRNativeGetCurrentPlayerIdentity()
    local name = nil
    if type(UnitNameUnmodified) == "function" then
        name = UnitNameUnmodified("player")
    elseif type(UnitName) == "function" then
        name = UnitName("player")
    end

    local realm = WGRNativeCurrentRealm()
    if not name or name == "" or not realm or realm == "" then
        return nil, nil, nil
    end

    local identity, key = WGRNativeCanonicalIdentity(name, realm)
    return identity, key, name, realm
end

-- When a second same-named character is learned, any legacy bare-name state
-- could only be anchored safely if exactly one same-named native record was
-- already known BEFORE this discovery. This covers both a direct live snapshot
-- and a later DataStore import of a newly discovered alt. If two duplicates are
-- first discovered together in the same bulk import, the old short name is
-- genuinely ambiguous and is deliberately left unresolved rather than guessed.
local function WGRNativeAnchorLegacyStateForNewDuplicate(native, name, newKey, preexistingKeys)
    if type(native) ~= "table" or not name or not newKey then return end

    local nameKey = string.lower(tostring(name))
    local prior = nil
    local priorCount = 0

    for key, record in pairs(native.characters or {}) do
        if key ~= newKey
            and type(record) == "table"
            and record.name
            and string.lower(tostring(record.name)) == nameKey
        then
            -- During bulk import, only a record that existed before the import
            -- began proves which character owned an older short-name state.
            -- A same-named record created earlier in this same queue is ambiguous.
            if preexistingKeys ~= nil and preexistingKeys[key] ~= true then
                return
            end

            prior = record
            priorCount = priorCount + 1
            if priorCount > 1 then return end
        end
    end

    if priorCount ~= 1 or not prior or not prior.identity then return end

    local exactKey = string.lower(tostring(prior.identity))

    local function ReplaceLegacyInPriorityList(list)
        if type(list) ~= "table" then return end
        for index, value in ipairs(list) do
            if string.lower(tostring(value or "")) == nameKey then
                list[index] = prior.identity
            end
        end
    end

    -- Preserve the identity of the character that already occupied this saved
    -- routing slot before the duplicate existed. This prevents the slot from
    -- changing meaning merely because the player later logs into another realm.
    ReplaceLegacyInPriorityList(WarboundGearRouterDB.routingPriority)
    if type(WarboundGearRouterDB.priorityBackup) == "table" then
        ReplaceLegacyInPriorityList(WarboundGearRouterDB.priorityBackup.priority)
    end

    if WarboundGearRouterDB.removedCharacters
        and WarboundGearRouterDB.removedCharacters[nameKey] ~= nil
        and WarboundGearRouterDB.removedCharacters[exactKey] == nil
    then
        local legacy = WarboundGearRouterDB.removedCharacters[nameKey]
        WarboundGearRouterDB.removedCharacters[nameKey] = nil
        if type(legacy) == "table" then
            legacy.name = prior.identity
            legacy.identity = prior.identity
            legacy.realm = prior.realm
            legacy.legacyAnchoredFrom = name
        end
        WarboundGearRouterDB.removedCharacters[exactKey] = legacy
    end

    if WarboundGearRouterDB.ignoredCharacters
        and WarboundGearRouterDB.ignoredCharacters[nameKey] ~= nil
        and WarboundGearRouterDB.ignoredCharacters[exactKey] == nil
    then
        WarboundGearRouterDB.ignoredCharacters[exactKey] =
            WarboundGearRouterDB.ignoredCharacters[nameKey]
        WarboundGearRouterDB.ignoredCharacters[nameKey] = nil
    end
end

local function WGRNativeGetLiveSpecInfo()
    local specIndex = nil
    if type(GetSpecialization) == "function" then
        specIndex = GetSpecialization()
    elseif C_SpecializationInfo
        and type(C_SpecializationInfo.GetSpecialization) == "function"
    then
        specIndex = C_SpecializationInfo.GetSpecialization()
    end

    if not specIndex then
        return nil, nil, nil
    end

    local specID, specName
    if type(GetSpecializationInfo) == "function" then
        specID, specName = GetSpecializationInfo(specIndex)
    elseif C_SpecializationInfo
        and type(C_SpecializationInfo.GetSpecializationInfo) == "function"
    then
        specID, specName = C_SpecializationInfo.GetSpecializationInfo(specIndex)
    end

    return specName, specIndex, specID
end

function WGRNativeSnapshotCurrentCharacter(reason)
    local native = WGRNativeDataEnsureDatabase()
    local identity, key, name, realm = WGRNativeGetCurrentPlayerIdentity()
    if not identity or not key then
        native.live = native.live or {}
        native.live.status = "identity_unavailable"
        native.live.lastReason = tostring(reason or "unknown")
        return false, "identity_unavailable"
    end

    local record = native.characters[key]
    local isNewLiveRecord = type(record) ~= "table"
    if isNewLiveRecord then
        record = {}
        native.characters[key] = record
    end

    record.identity = identity
    record.key = key
    record.name = name
    record.realm = realm
    record.account = record.account or "Default"
    record.sourceProvider = "WBGRLive"
    record.liveFieldsVersion = WGR_NATIVE_LIVE_FIELDS_VERSION
    record.lastLiveSnapshot = WGRNativeNow()
    record.lastLiveSnapshotReason = tostring(reason or "unknown")

    if type(UnitGUID) == "function" then
        record.guid = UnitGUID("player") or record.guid
    end

    if type(UnitLevel) == "function" then
        local level = UnitLevel("player")
        if tonumber(level) then record.level = level end
    end

    if type(UnitClass) == "function" then
        local className, classToken, classID = UnitClass("player")
        if className then record.className = className end
        if classToken then record.classToken = classToken end
        if classID then record.classID = classID end
    end

    if type(UnitFactionGroup) == "function" then
        local faction = UnitFactionGroup("player")
        if faction then record.faction = faction end
    end

    local specName, specIndex, specID = WGRNativeGetLiveSpecInfo()
    if specIndex then
        record.activeSpecName = specName
        record.activeSpecIndex = specIndex
        record.activeSpecID = specID
    end

    if type(GetAverageItemLevel) == "function" then
        local averageItemLevel, equippedAverageItemLevel = GetAverageItemLevel()
        if tonumber(averageItemLevel) then
            record.averageItemLevel = averageItemLevel
        end
        if tonumber(equippedAverageItemLevel) then
            record.averageItemLevelEquipped = equippedAverageItemLevel
        end
    end

    record.equipment = type(record.equipment) == "table"
        and record.equipment
        or {}

    if type(GetInventoryItemLink) == "function" then
        for slotID = WGR_NATIVE_EQUIPMENT_FIRST_SLOT,
                     WGR_NATIVE_EQUIPMENT_LAST_SLOT
        do
            record.equipment[slotID] = GetInventoryItemLink("player", slotID)
        end
    end

    native.live = type(native.live) == "table" and native.live or {}
    native.live.status = "complete"
    native.live.lastReason = record.lastLiveSnapshotReason
    native.live.lastIdentity = identity
    native.live.lastKey = key
    native.live.lastSnapshot = record.lastLiveSnapshot

    if isNewLiveRecord then
        WGRNativeAnchorLegacyStateForNewDuplicate(native, name, key, nil)
    end

    WGRNativeMarkDuplicateNames(native)

    -- A newly learned live character becomes discoverable immediately in both
    -- migrated and standalone installs. Invalidate the mature name->handle
    -- index first so a pre-bootstrap miss cannot remain cached.
    if isNewLiveRecord and WGRNativeDataProviderIsReady() then
        if type(WGRInvalidateCharacterIndex) == "function" then
            WGRInvalidateCharacterIndex()
        end
        if type(WGRRefreshRoutingPriorityDiscovery) == "function" then
            WGRRefreshRoutingPriorityDiscovery()
        end
        if type(WGRRefreshRosterIfOpen) == "function" then
            WGRRefreshRosterIfOpen()
        end
    end

    return true, record
end

local function WGRNativeImportCharacter(native, entry, serial, preexistingKeys)
    local character = entry.character
    local name = entry.name
    local realm = entry.realm

    local okName, providerName = WGRNativeSafeCall(
        WGRDataGetCharacterName,
        character
    )
    if okName and providerName and providerName ~= "" then
        name = providerName
    end

    local identity, key = WGRNativeCanonicalIdentity(name, realm)
    if not identity or not key then
        return false, "invalid_identity"
    end

    local record = native.characters[key]
    local isNewImportRecord = type(record) ~= "table"
    if isNewImportRecord then
        record = {}
        native.characters[key] = record
    end

    local liveAuthority = WGRNativeRecordHasLiveAuthority(record)

    record.identity = identity
    record.key = key
    record.name = name
    record.realm = realm
    record.account = "Default"
    if not liveAuthority then
        record.sourceProvider = "DataStore"
    end
    record.sourceCharacterKey = type(character) == "string"
        and character
        or tostring(character)

    if isNewImportRecord then
        WGRNativeAnchorLegacyStateForNewDuplicate(
            native,
            name,
            key,
            preexistingKeys
        )
    end

    record.lastShadowImport = WGRNativeNow()
    record.lastImportSerial = serial

    if not liveAuthority then
        local okLevel, level = WGRNativeSafeCall(
            WGRDataGetCharacterLevel,
            character
        )
        if okLevel then
            record.level = level
        end

        local okClass, className, classToken = WGRNativeSafeCall(
            WGRDataGetCharacterClass,
            character
        )
        if okClass then
            record.className = className
            record.classToken = classToken
        end

        if WGRDataProviderHas("GetActiveSpecInfo") then
            local okSpec, specName, specIndex = WGRNativeSafeCall(
                WGRDataGetActiveSpecInfo,
                character
            )
            if okSpec then
                record.activeSpecName = specName
                record.activeSpecIndex = specIndex

                -- Fresh standalone installs should not require a login on every
                -- historical level-10+ character merely to populate the Roster
                -- Spec column. During the one-time DataStore import, seed a
                -- remembered spec only when WBGR has no existing remembered
                -- value for this canonical identity or its legacy short-name
                -- key. Mature/live WBGR state always wins, and SaveCurrentSpec()
                -- will replace this seed the next time the character is observed
                -- directly from Blizzard APIs.
                local level = tonumber(record.level) or 0
                local classID = WGRClassIDs and (
                    WGRClassIDs[record.classToken]
                    or WGRClassIDs[record.className]
                ) or nil
                local classSpecs = classID
                    and WGRClassSpecIDs
                    and WGRClassSpecIDs[classID]
                    or nil
                local specID = classSpecs
                    and tonumber(specIndex)
                    and classSpecs[tonumber(specIndex)]
                    or nil

                local specs = WarboundGearRouterDB
                    and WarboundGearRouterDB.specs
                    or nil
                if specs
                    and level >= 10
                    and specID
                    and identity
                    and name
                then
                    local canonicalKey = tostring(identity)
                    local lowerCanonicalKey = string.lower(canonicalKey)
                    local legacyKey = tostring(name)
                    local lowerLegacyKey = string.lower(legacyKey)
                    local existing =
                        specs[canonicalKey]
                        or specs[lowerCanonicalKey]
                        or specs[legacyKey]
                        or specs[lowerLegacyKey]

                    if not existing then
                        specs[canonicalKey] = {
                            specID = specID,
                            specName = (specName and specName ~= "") and specName
                                or (WGRSpecNamesByID and WGRSpecNamesByID[specID])
                                or tostring(specID),
                            class = record.classToken or record.className,
                            classID = classID,
                            level = level,
                            updated = WGRNativeNow(),
                            source = "DataStoreMigration",
                        }
                    end
                end
            end
        else
            record.activeSpecName = nil
            record.activeSpecIndex = nil
        end
    end

    -- DataStore may seed historical playtime for upgraded users, but once WBGR
    -- has an exact Blizzard TIME_PLAYED_MSG baseline it remains authoritative.
    if record.realPlayTimeSource ~= "BlizzardTimePlayed" then
        local okPlay, playTime = WGRNativeSafeCall(
            WGRDataGetRealPlayTime,
            character
        )
        playTime = tonumber(playTime)
        if okPlay and playTime and playTime > 0 then
            record.realPlayTime = playTime
            record.realPlayTimeSource = "DataStore"
            record.realPlayTimeCapturedAt = WGRNativeNow()
        end
    end

    if not liveAuthority then
        if WGRDataProviderHas("GetAverageItemLevel") then
            local okAverage, averageItemLevel = WGRNativeSafeCall(
                WGRDataGetAverageItemLevel,
                character
            )
            if okAverage then
                record.averageItemLevel = averageItemLevel
            end
        else
            record.averageItemLevel = nil
        end

        record.equipment = type(record.equipment) == "table"
            and record.equipment
            or {}

        for slotID = WGR_NATIVE_EQUIPMENT_FIRST_SLOT,
                     WGR_NATIVE_EQUIPMENT_LAST_SLOT
        do
            local okItem, item = WGRNativeSafeCall(
                WGRDataGetInventoryItem,
                character,
                slotID
            )

            if okItem then
                record.equipment[slotID] = item
            end
        end
    end

    -- Mirror legacy name-only state for later migration analysis only. It is
    -- deliberately NOT consumed by routing, because duplicate names on two
    -- realms can make the old state ambiguous.
    local legacyNameKey = string.lower(tostring(name))
    record.legacyNameState = {
        nameKey = legacyNameKey,
        removed = WarboundGearRouterDB.removedCharacters
            and WarboundGearRouterDB.removedCharacters[legacyNameKey]
            and true
            or false,
        ignored = WarboundGearRouterDB.ignoredCharacters
            and WarboundGearRouterDB.ignoredCharacters[legacyNameKey]
            and true
            or false,
    }

    return true
end

WGRNativeMarkDuplicateNames = function(native)
    local counts = {}

    for _, record in pairs(native.characters) do
        if type(record) == "table" and record.name then
            local nameKey = string.lower(tostring(record.name))
            counts[nameKey] = (counts[nameKey] or 0) + 1
        end
    end

    for _, record in pairs(native.characters) do
        if type(record) == "table" and record.name then
            local nameKey = string.lower(tostring(record.name))
            local count = counts[nameKey] or 0
            record.duplicateNameCount = count
            record.duplicateName = count > 1
            record.legacyNameStateAmbiguous = count > 1
                and record.legacyNameState ~= nil
                or false
        end
    end
end

-- Convert older SavedVariables to stable canonical Name-Realm identity.
-- v0.73ao expands the migration beyond roster/remove state: every persisted
-- map whose top-level key represents a character is canonicalized here.
-- Ambiguous legacy duplicate names are never guessed.
local function WGRNativeResolveSavedIdentity(native, identity)
    if identity == nil then return nil, "invalid" end
    local raw = tostring(identity):match("^%s*(.-)%s*$")
    if raw == "" then return raw, "invalid" end

    local exact = native.characters[string.lower(raw)]
    if type(exact) == "table" and exact.identity then
        return exact.identity, "exact"
    end

    local wanted = string.lower(raw)
    local found = nil
    local count = 0
    for _, record in pairs(native.characters or {}) do
        if type(record) == "table"
            and record.name
            and string.lower(tostring(record.name)) == wanted
        then
            found = record
            count = count + 1
            if count > 1 then
                return nil, "ambiguous"
            end
        end
    end

    if count == 1 and found and found.identity then
        return found.identity, "legacy_unique"
    end

    return raw, "unknown"
end

local function WGRNativeMigratePriorityList(native, list)
    if type(list) ~= "table" then return end

    local migrated = {}
    local seen = {}
    for _, identity in ipairs(list) do
        local canonical, status = WGRNativeResolveSavedIdentity(native, identity)
        -- An ambiguous bare alias after multiple same-name realms are known
        -- is not a third character. Drop it from routing.
        if canonical and canonical ~= "" and status ~= "ambiguous" then
            local key = string.lower(canonical)
            if not seen[key] then
                migrated[#migrated + 1] = canonical
                seen[key] = true
            end
        end
    end

    for i = #list, 1, -1 do list[i] = nil end
    for i, value in ipairs(migrated) do list[i] = value end
end

local function WGRNativeMigrateCharacterStateMap(native, map, isRemovedMap)
    if type(map) ~= "table" then return end

    local moves = {}
    for stateKey, value in pairs(map) do
        local sourceIdentity = stateKey
        if isRemovedMap and type(value) == "table" then
            sourceIdentity = value.identity or value.name or stateKey
        end

        local canonical, status = WGRNativeResolveSavedIdentity(native, sourceIdentity)
        if canonical and canonical ~= "" and status ~= "ambiguous" and status ~= "unknown" then
            local targetKey = string.lower(canonical)
            local oldKey = string.lower(tostring(stateKey))
            if targetKey ~= oldKey then
                moves[#moves + 1] = { oldKey=stateKey, targetKey=targetKey, value=value, canonical=canonical }
            elseif isRemovedMap and type(value) == "table" then
                value.name = canonical
                value.identity = canonical
            end
        end
    end

    for _, move in ipairs(moves) do
        -- Prefer an already-canonical record if both forms exist. The legacy
        -- alias is redundant and must not remain as a second visible row.
        if map[move.targetKey] == nil then
            map[move.targetKey] = move.value
            if isRemovedMap and type(move.value) == "table" then
                move.value.name = move.canonical
                move.value.identity = move.canonical
            end
        end
        map[move.oldKey] = nil
    end
end

local function WGRNativeMergeCharacterStateValue(target, source, depth)
    if target == nil then return source end
    if source == nil then return target end
    if type(target) ~= "table" or type(source) ~= "table" then
        return target
    end

    depth = tonumber(depth) or 0
    if depth > 5 then return target end

    for key, value in pairs(source) do
        if target[key] == nil then
            target[key] = value
        elseif type(target[key]) == "table" and type(value) == "table" then
            WGRNativeMergeCharacterStateValue(target[key], value, depth + 1)
        end
    end

    return target
end

local function WGRNativeMigratePerCharacterMap(native, map)
    if type(map) ~= "table" then return end

    local moves = {}
    for stateKey, value in pairs(map) do
        if stateKey ~= "__warband_bank" then
            local canonical, status = WGRNativeResolveSavedIdentity(native, stateKey)
            if canonical and canonical ~= ""
                and status ~= "ambiguous"
                and status ~= "unknown"
            then
                local targetKey = string.lower(canonical)
                local oldKey = string.lower(tostring(stateKey))
                if targetKey ~= oldKey or tostring(stateKey) ~= targetKey then
                    moves[#moves + 1] = {
                        oldKey = stateKey,
                        targetKey = targetKey,
                        value = value,
                        canonical = canonical,
                    }
                end
            end
        end
    end

    for _, move in ipairs(moves) do
        local existing = map[move.targetKey]
        if existing == nil then
            map[move.targetKey] = move.value
        elseif existing ~= move.value then
            map[move.targetKey] = WGRNativeMergeCharacterStateValue(
                existing,
                move.value,
                0
            )
        end
        map[move.oldKey] = nil

        local migrated = map[move.targetKey]
        if type(migrated) == "table" then
            if migrated.character ~= nil then migrated.character = move.canonical end
            if migrated.identity ~= nil then migrated.identity = move.canonical end
        end
    end
end

local function WGRNativeMigrateStorageCleanupCharacterRecords(native)
    local saved = WarboundGearRouterDB
        and WarboundGearRouterDB.storageCleanupInventory
        or nil
    if type(saved) ~= "table" or type(saved.characters) ~= "table" then return end

    for _, record in pairs(saved.characters) do
        if type(record) == "table" then
            local source = record.identity
            if (not source or source == "") and record.name and record.realm then
                source = tostring(record.name) .. "-" .. tostring(record.realm)
            end
            source = source or record.name

            local canonical, status = WGRNativeResolveSavedIdentity(native, source)
            if canonical and canonical ~= ""
                and status ~= "ambiguous"
                and status ~= "unknown"
            then
                record.identity = canonical
            end
        end
    end
end

local function WGRNativeMigrateStorageCleanupMarks(native)
    local marks = WarboundGearRouterDB
        and WarboundGearRouterDB.storageCleanupDisposalMarks
        or nil
    if type(marks) ~= "table" then return end

    for _, mark in pairs(marks) do
        if type(mark) == "table" then
            for _, field in ipairs({ "owner", "markedBy", "originalRecipient" }) do
                local value = mark[field]
                if value and value ~= "" and value ~= "Shared Warbank" then
                    local canonical, status = WGRNativeResolveSavedIdentity(native, value)
                    if canonical and canonical ~= ""
                        and status ~= "ambiguous"
                        and status ~= "unknown"
                    then
                        mark[field] = canonical
                    end
                end
            end
        end
    end
end


local function WGRNativeMigrateStorageCleanupRecipients(native)
    local settings = WarboundGearRouterDB
        and WarboundGearRouterDB.storageCleanup
        or nil
    if type(settings) ~= "table" then return end

    for _, field in ipairs({ "warboundRecipient", "boeRecipient" }) do
        local value = settings[field]
        if value and value ~= "" and value ~= "CURRENT" then
            local canonical, status = WGRNativeResolveSavedIdentity(native, value)
            if canonical and canonical ~= ""
                and status ~= "ambiguous"
                and status ~= "unknown"
            then
                settings[field] = canonical
            end
        end
    end
end

local function WGRNativeMigrateTodoDismissalCharacterKeys(native)
    local dismissals = WarboundGearRouterDB
        and WarboundGearRouterDB.todoDismissals
        or nil
    if type(dismissals) ~= "table" then return end

    local moves = {}
    for key, value in pairs(dismissals) do
        local prefix, identity, suffix = tostring(key):match("^(INIT):([^:]+):(.*)$")
        if not prefix then
            prefix, identity, suffix = tostring(key):match("^(DISPOSE):([^:]+):(.*)$")
        end
        if prefix and identity and suffix then
            local canonical, status = WGRNativeResolveSavedIdentity(native, identity)
            if canonical and canonical ~= ""
                and status ~= "ambiguous"
                and status ~= "unknown"
            then
                local target = prefix .. ":" .. canonical .. ":" .. suffix
                if target ~= key then
                    moves[#moves + 1] = { oldKey=key, targetKey=target, value=value }
                end
            end
        end
    end

    for _, move in ipairs(moves) do
        if dismissals[move.targetKey] == nil then
            dismissals[move.targetKey] = move.value
        end
        dismissals[move.oldKey] = nil
    end
end

local function WGRNativePruneRemovedFromPriority(native, list)
    if type(list) ~= "table"
        or type(WarboundGearRouterDB) ~= "table"
        or type(WarboundGearRouterDB.removedCharacters) ~= "table"
    then
        return
    end

    local removed = {}
    for stateKey, record in pairs(WarboundGearRouterDB.removedCharacters) do
        local sourceIdentity = stateKey
        if type(record) == "table" then
            sourceIdentity = record.identity or record.name or stateKey
        end

        local canonical, status = WGRNativeResolveSavedIdentity(native, sourceIdentity)
        if canonical and canonical ~= "" and status ~= "ambiguous" and status ~= "unknown" then
            removed[string.lower(canonical)] = true
        end
    end

    for index = #list, 1, -1 do
        local canonical, status = WGRNativeResolveSavedIdentity(native, list[index])
        if canonical and canonical ~= ""
            and status ~= "ambiguous" and status ~= "unknown"
            and removed[string.lower(canonical)]
        then
            table.remove(list, index)
        end
    end
end

local function WGRNativeMigrateSavedIdentitySpine(native)
    if type(WarboundGearRouterDB) ~= "table" then return end

    WGRNativeMigratePriorityList(native, WarboundGearRouterDB.routingPriority)
    if type(WarboundGearRouterDB.priorityBackup) == "table" then
        WGRNativeMigratePriorityList(native, WarboundGearRouterDB.priorityBackup.priority)
    end

    WGRNativeMigrateCharacterStateMap(native, WarboundGearRouterDB.removedCharacters, true)
    WGRNativeMigrateCharacterStateMap(native, WarboundGearRouterDB.ignoredCharacters, false)

    -- All of these tables are keyed directly by character identity.  Older
    -- builds used a short name; v0.73ao moves safe unique aliases to the same
    -- canonical Name-Realm key used by routing.
    for _, mapName in ipairs({
        "heldGearSnapshots",
        "todoGearSnapshots",
        "todoSpecAttempts",
        "specWeaponBaselines",
        "acceptedIncompleteWeaponBaselines",
        "ownedWeaponComponents",
        "specTrinketBaselines",
        "ownedTrinketComponents",
        "characterOverrides",
        "customSpecs",
        "weaponModes",
        "customWeaponPreferences",
    }) do
        WGRNativeMigratePerCharacterMap(native, WarboundGearRouterDB[mapName])
    end

    WGRNativeMigrateStorageCleanupCharacterRecords(native)
    WGRNativeMigrateStorageCleanupMarks(native)
    WGRNativeMigrateStorageCleanupRecipients(native)
    WGRNativeMigrateTodoDismissalCharacterKeys(native)

    -- Canonicalization alone is not enough: old builds can leave a character
    -- in routingPriority while the same canonical identity is Removed. Enforce
    -- the invariant immediately during migration, independent of startup order.
    WGRNativePruneRemovedFromPriority(native, WarboundGearRouterDB.routingPriority)
end

-- Native provider-compatible read surface. These functions mirror the original
-- DataStore provider contract so the mature routing engine can stay unchanged.
function WGRNativeDataProviderIsReady()
    local native = WGRNativeDataEnsureDatabase()

    -- A DataStore migration/reference import deliberately owns the provider
    -- seam while it is running so it cannot recursively seed itself from native
    -- records. Outside that narrow window, DataStore import status is not a
    -- prerequisite for standalone operation.
    if native.import.status == "running" then return false end

    -- The current logged-in character is our bootstrap anchor. A fresh install
    -- becomes ready from live authority; an existing database with a previously
    -- completed migration may also remain ready during the brief realm-transition
    -- window before its next live refresh. This remains an O(1) exact-key lookup.
    local _, currentKey = WGRNativeGetCurrentPlayerIdentity()
    if not currentKey then return false end

    local record = native.characters[currentKey]
    if type(record) ~= "table" then return false end

    -- A live snapshot is independently sufficient for standalone bootstrap. A
    -- previously completed migration is also sufficient for an already-known
    -- character so identity/display behavior remains available during realm
    -- transitions before the next live refresh lands.
    return WGRNativeRecordHasLiveAuthority(record)
        or native.import.status == "complete"
end

function WGRNativeDataProviderOwnsHandle(character)
    if not WGRNativeDataProviderIsReady() then return false end
    if type(character) ~= "string" or character == "" then return false end

    local native = WGRNativeDataEnsureDatabase()
    return type(native.characters[string.lower(character)]) == "table"
end

local function WGRNativeProviderResolveRecord(character)
    local native = WGRNativeDataEnsureDatabase()

    if type(character) == "table" then
        if character.key and native.characters[character.key] == character then
            return character
        end
        if character.key then
            return native.characters[string.lower(tostring(character.key))]
        end
        return nil
    end

    if type(character) ~= "string" or character == "" then
        return nil
    end

    return native.characters[string.lower(character)]
end

function WGRNativeProviderGetName()
    return "WBGRNativeSameRealm"
end

function WGRNativeDataGetRealms(account)
    local native = WGRNativeDataEnsureDatabase()
    local realms = {}
    for _, record in pairs(native.characters) do
        if type(record) == "table"
            and record.realm
            and (account == nil or record.account == account)
        then
            realms[record.realm] = true
        end
    end
    return realms
end

function WGRNativeDataGetCharacters(realm, account)
    local native = WGRNativeDataEnsureDatabase()
    realm = realm or WGRNativeCurrentRealm()
    if not realm then return {} end

    local characters = {}
    for _, record in pairs(native.characters) do
        if type(record) == "table"
            and record.name
            and record.realm == realm
            and (account == nil or record.account == account)
        then
            -- Provider consumers treat character handles as opaque values and
            -- pass them back into the remaining provider methods. The native
            -- canonical key is therefore a compact, realm-safe native handle.
            characters[record.name] = record.key
        end
    end
    return characters
end

-- Account-wide native roster. Keys are stable canonical Name-Realm routing
-- identities on every realm. Values remain opaque canonical native handles.
function WGRNativeDataGetAccountCharacters(account)
    local native = WGRNativeDataEnsureDatabase()
    local characters = {}

    for _, record in pairs(native.characters) do
        if type(record) == "table"
            and record.name
            and record.realm
            and record.key
            and (account == nil or record.account == account)
        then
            local identity = WGRNativeDataGetCharacterRoutingIdentity(record.key)
            if identity and identity ~= "" then
                characters[identity] = record.key
            end
        end
    end

    return characters
end

function WGRNativeDataGetCharacterRealm(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.realm or nil
end

function WGRNativeDataGetCharacterCanonicalIdentity(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.identity or nil
end

function WGRNativeDataGetCurrentCharacterCanonicalIdentity()
    local identity = WGRNativeGetCurrentPlayerIdentity()
    return identity
end

-- Every real character uses one stable canonical Name-Realm identity internally.
-- Presentation and Blizzard addressing are separate layers: the UI may hide or
-- abbreviate the realm, and same-realm API addressing may use the short name,
-- but routing/storage identity never changes when the logged-in realm changes.
function WGRNativeDataGetCharacterRoutingIdentity(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.identity or nil
end

local function WGRNativeFindRecordForIdentity(identity)
    if identity == nil then return nil, 0 end
    local raw = tostring(identity):match("^%s*(.-)%s*$")
    if raw == "" then return nil, 0 end

    local native = WGRNativeDataEnsureDatabase()

    -- Full canonical identities are exact and therefore always safe.
    local exact = native.characters[string.lower(raw)]
    if type(exact) == "table" then
        return exact, 1
    end

    -- A bare name is safe only when exactly one native record owns it.
    local wanted = string.lower(raw)
    local found = nil
    local count = 0
    for _, record in pairs(native.characters) do
        if type(record) == "table"
            and record.name
            and string.lower(tostring(record.name)) == wanted
        then
            count = count + 1
            found = record
            if count > 1 then
                return nil, count
            end
        end
    end

    return found, count
end

function WGRNativeDataIsAmbiguousLegacyName(identity)
    if identity == nil then return false end
    local raw = tostring(identity):match("^%s*(.-)%s*$")
    if raw == "" then return false end

    local native = WGRNativeDataEnsureDatabase()
    if type(native.characters[string.lower(raw)]) == "table" then
        return false
    end

    local _, count = WGRNativeFindRecordForIdentity(raw)
    return count > 1
end

function WGRNativeDataCanonicalizeRoutingIdentity(identity)
    if identity == nil then return nil end
    local raw = tostring(identity):match("^%s*(.-)%s*$")
    if raw == "" then return raw end

    local record, count = WGRNativeFindRecordForIdentity(raw)
    if type(record) == "table" and record.identity then
        return record.identity
    end

    -- A legacy short name shared by multiple realms has no safe meaning. Keep
    -- it unresolved rather than silently binding it to whichever realm is live.
    if count > 1 then
        return raw
    end

    return raw
end

-- Saved per-character state always uses canonical Name-Realm for a resolved
-- character. Only an old ambiguous bare-name record remains unresolved until
-- the user explicitly clears it; it must never change meaning with current realm.
function WGRNativeDataGetStateIdentity(identity)
    if identity == nil then return nil end

    local canonical = WGRNativeDataCanonicalizeRoutingIdentity(identity)
    if not canonical or canonical == "" then return canonical end

    local record, count = WGRNativeFindRecordForIdentity(canonical)
    if count > 1 then
        return canonical
    end

    return type(record) == "table" and record.identity or canonical
end

function WGRNativeDataIsOffRealmRoutingIdentity(identity)
    if identity == nil then return false end
    local canonical = WGRNativeDataCanonicalizeRoutingIdentity(identity)
    local record, count = WGRNativeFindRecordForIdentity(canonical)
    if count > 1 then return false end

    return type(record) == "table"
        and record.realm ~= WGRNativeCurrentRealm()
end

local function WGRNativeAbbreviateRealmName(realm)
    local raw = tostring(realm or ""):match("^%s*(.-)%s*$") or ""
    if raw == "" then return raw end

    local words = {}
    for word in raw:gmatch("%S+") do
        local first = word:match("[%a%d]")
        if first then
            words[#words + 1] = string.upper(first)
        end
    end

    -- Multi-word realms use initials: Scarlet Crusade -> SC, Area 52 -> A5.
    if #words >= 2 then
        return table.concat(words)
    end

    -- Short single-word realms are already compact. Longer ones use a readable
    -- three-character prefix. This is display-only and never becomes identity.
    if #raw <= 4 then return raw end
    return raw:sub(1, 3)
end

function WGRNativeDataFormatCharacterDisplayName(identity)
    if identity == nil then return nil end
    local raw = tostring(identity):match("^%s*(.-)%s*$")
    if raw == "" then return raw end

    local record, count = WGRNativeFindRecordForIdentity(raw)
    if count > 1 then
        -- This is a legacy ambiguous short name, not a real character identity.
        -- Never make the UI imply that it belongs to the currently logged realm.
        return raw
    end

    if type(record) ~= "table"
        or not record.name
        or not record.realm
    then
        return raw
    end

    if record.realm == WGRNativeCurrentRealm() then
        return record.name
    end

    local suffix = WGRNativeAbbreviateRealmName(record.realm)
    if not suffix or suffix == "" then
        return record.name
    end

    return record.name .. "-" .. suffix
end

-- Operational character address. This is intentionally NOT a display label.
-- Same-realm characters use the normal short name. Off-realm mail addressing
-- uses Blizzard's normalized realm spelling (spaces, hyphens, and periods
-- removed) while canonical WBGR identity continues to preserve the real realm
-- name exactly as learned/stored.
function WGRNativeDataGetCharacterAddress(identity)
    if identity == nil then return nil end

    local canonical = WGRNativeDataCanonicalizeRoutingIdentity(identity)
    local record, count = WGRNativeFindRecordForIdentity(canonical)
    if count > 1 then
        -- An ambiguous legacy short name is not safe to address operationally.
        return canonical or identity
    end

    if type(record) ~= "table" or not record.name then
        return canonical or identity
    end

    if record.realm == WGRNativeCurrentRealm() then
        return record.name
    end

    local normalizedRealm = tostring(record.realm or ""):gsub("[%s%-%.]", "")
    if normalizedRealm == "" then
        return record.identity or canonical or identity
    end

    return tostring(record.name) .. "-" .. normalizedRealm
end

function WGRNativeDataGetLegacyNameIfUnambiguous(identity)
    if identity == nil then return nil end
    local canonical = WGRNativeDataCanonicalizeRoutingIdentity(identity)
    local record, count = WGRNativeFindRecordForIdentity(canonical)

    if count > 1
        or type(record) ~= "table"
        or not record.name
        or tonumber(record.duplicateNameCount or 0) > 1
    then
        return nil
    end

    return record.name
end

function WGRNativeDataGetCharacterName(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.name or nil
end

function WGRNativeDataGetCharacterLevel(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.level or nil
end

function WGRNativeDataGetCharacterClass(character)
    local record = WGRNativeProviderResolveRecord(character)
    if not record then return nil end
    return record.className, record.classToken
end

function WGRNativeDataGetInventoryItem(character, slotID)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.equipment and record.equipment[slotID] or nil
end

function WGRNativeDataGetActiveSpecInfo(character)
    local record = WGRNativeProviderResolveRecord(character)
    if not record then return nil end
    return record.activeSpecName, record.activeSpecIndex
end

local function WGRNativePlaytimeCurrentRecord()
    local native = WGRNativeDataEnsureDatabase()
    local _, key = WGRNativeGetCurrentPlayerIdentity()
    if not key then return native, nil, nil end
    return native, key, native.characters[key]
end

local function WGRNativePlaytimeStartSession()
    local _, key, record = WGRNativePlaytimeCurrentRecord()
    if not key or type(record) ~= "table" then return false end

    WGRNativePlaytimeSession.key = key
    WGRNativePlaytimeSession.lastCheckpoint = WGRNativeNow()
    WGRNativePlaytimeSession.requestPending = false
    WGRNativePlaytimeSession.requestedKey = nil
    return true
end

local function WGRNativePlaytimeCheckpoint(refreshRoster)
    local _, currentKey, record = WGRNativePlaytimeCurrentRecord()
    if not currentKey
        or currentKey ~= WGRNativePlaytimeSession.key
        or type(record) ~= "table"
    then
        return false
    end

    local now = WGRNativeNow()
    local last = tonumber(WGRNativePlaytimeSession.lastCheckpoint)
    local baseline = tonumber(record.realPlayTime)
    if not last then
        WGRNativePlaytimeSession.lastCheckpoint = now
        return false
    end

    local elapsed = math.max(0, now - last)
    WGRNativePlaytimeSession.lastCheckpoint = now
    if not baseline or elapsed <= 0 then return false end

    record.realPlayTime = baseline + elapsed
    record.realPlayTimeUpdatedAt = now
    record.realPlayTimeSessionTracked = true

    if refreshRoster and type(WGRRefreshRosterIfOpen) == "function" then
        WGRRefreshRosterIfOpen()
    end
    return true
end

local function WGRNativePlaytimeRequestIfMissing()
    local _, key, record = WGRNativePlaytimeCurrentRecord()
    if not key or type(record) ~= "table" then return false end
    local known = tonumber(record.realPlayTime)
    if known and (known > 0 or record.realPlayTimeSource == "BlizzardTimePlayed") then
        return false
    end
    if WGRNativePlaytimeSession.requestPending then return false end
    if type(RequestTimePlayed) ~= "function" then return false end

    WGRNativePlaytimeSession.requestPending = true
    WGRNativePlaytimeSession.requestedKey = key
    local ok = pcall(RequestTimePlayed)
    if not ok then
        WGRNativePlaytimeSession.requestPending = false
        WGRNativePlaytimeSession.requestedKey = nil
        return false
    end
    return true
end

local function WGRNativePlaytimeReceive(totalTimePlayed, timePlayedThisLevel)
    local _, key, record = WGRNativePlaytimeCurrentRecord()
    totalTimePlayed = tonumber(totalTimePlayed)
    timePlayedThisLevel = tonumber(timePlayedThisLevel)
    if not key or type(record) ~= "table" or not totalTimePlayed then
        return false
    end

    local now = WGRNativeNow()
    record.realPlayTime = math.max(0, totalTimePlayed)
    record.realPlayTimeThisLevel = timePlayedThisLevel
    record.realPlayTimeSource = "BlizzardTimePlayed"
    record.realPlayTimeCapturedAt = now
    record.realPlayTimeUpdatedAt = now
    record.realPlayTimeSessionTracked = true

    WGRNativePlaytimeSession.key = key
    WGRNativePlaytimeSession.lastCheckpoint = now
    WGRNativePlaytimeSession.requestPending = false
    WGRNativePlaytimeSession.requestedKey = nil

    if type(WGRRefreshRosterIfOpen) == "function" then
        WGRRefreshRosterIfOpen()
    end
    return true
end

function WGRNativeDataGetRealPlayTime(character)
    local record = WGRNativeProviderResolveRecord(character)
    if not record then return nil end

    local total = tonumber(record.realPlayTime)
    if total == nil then return nil end

    -- Show the logged-in character's current session immediately between
    -- periodic persisted checkpoints. Offline characters use their saved total.
    if record.key
        and record.key == WGRNativePlaytimeSession.key
        and tonumber(WGRNativePlaytimeSession.lastCheckpoint)
    then
        total = total + math.max(
            0,
            WGRNativeNow() - WGRNativePlaytimeSession.lastCheckpoint
        )
    end

    return total
end

function WGRNativeDataGetAverageItemLevel(character)
    local record = WGRNativeProviderResolveRecord(character)
    return record and record.averageItemLevel or nil
end

local function WGRNativeCompareCurrentRealm(native)
    -- Compare the two provider contracts rather than reaching into native
    -- record fields directly. This proves that the native source can answer
    -- the same questions the mature engine already asks, while DataStore still
    -- remains the production provider.
    local summary = {
        timestamp = WGRNativeNow(),
        checkedCharacters = 0,
        checkedEquipmentSlots = 0,
        mismatchCount = 0,
        liveDriftCount = 0,
        missingNativeCount = 0,
        fields = {},
        liveDriftFields = {},
        productionProvider = WGRDataProviderGetName(),
        nativeProvider = WGRNativeProviderGetName(),
    }

    local function mismatch(field)
        summary.mismatchCount = summary.mismatchCount + 1
        summary.fields[field] = (summary.fields[field] or 0) + 1
    end

    local function liveDrift(field)
        summary.liveDriftCount = summary.liveDriftCount + 1
        summary.liveDriftFields[field] = (summary.liveDriftFields[field] or 0) + 1
    end

    local realm = WGRNativeCurrentRealm()
    if not realm then
        summary.status = "no_current_realm"
        native.parity.last = summary
        return summary
    end

    local okCharacters, dataStoreCharacters = WGRNativeSafeCall(
        WGRDataGetCharacters,
        realm
    )
    if not okCharacters or type(dataStoreCharacters) ~= "table" then
        summary.status = "provider_unavailable"
        native.parity.last = summary
        return summary
    end

    local nativeCharacters = WGRNativeDataGetCharacters(realm)

    for fallbackName, dataStoreCharacter in pairs(dataStoreCharacters) do
        local okName, name = WGRNativeSafeCall(
            WGRDataGetCharacterName,
            dataStoreCharacter
        )
        if not okName or not name or name == "" then
            name = fallbackName
        end

        local nativeCharacter = nativeCharacters[name]
        summary.checkedCharacters = summary.checkedCharacters + 1

        if not nativeCharacter then
            summary.missingNativeCount = summary.missingNativeCount + 1
            mismatch("missing_native")
        else
            local record = WGRNativeProviderResolveRecord(nativeCharacter)
            local liveAuthority = WGRNativeRecordHasLiveAuthority(record)

            if WGRNativeDataGetCharacterName(nativeCharacter) ~= name then
                mismatch("name")
            end

            local okLevel, level = WGRNativeSafeCall(WGRDataGetCharacterLevel, dataStoreCharacter)
            if okLevel and WGRNativeDataGetCharacterLevel(nativeCharacter) ~= level then
                if liveAuthority then liveDrift("level") else mismatch("level") end
            end

            local okClass, className, classToken = WGRNativeSafeCall(WGRDataGetCharacterClass, dataStoreCharacter)
            if okClass then
                local nativeClassName, nativeClassToken = WGRNativeDataGetCharacterClass(nativeCharacter)
                if nativeClassName ~= className or nativeClassToken ~= classToken then
                    mismatch("class")
                end
            end

            if WGRDataProviderHas("GetActiveSpecInfo") then
                local okSpec, specName, specIndex = WGRNativeSafeCall(
                    WGRDataGetActiveSpecInfo,
                    dataStoreCharacter
                )
                if okSpec then
                    local nativeSpecName, nativeSpecIndex = WGRNativeDataGetActiveSpecInfo(nativeCharacter)
                    if nativeSpecName ~= specName or nativeSpecIndex ~= specIndex then
                        if liveAuthority then liveDrift("active_spec") else mismatch("active_spec") end
                    end
                end
            end

            local okPlay, playTime = WGRNativeSafeCall(WGRDataGetRealPlayTime, dataStoreCharacter)
            if okPlay and WGRNativeDataGetRealPlayTime(nativeCharacter) ~= playTime then
                if liveAuthority then liveDrift("play_time") else mismatch("play_time") end
            end

            if WGRDataProviderHas("GetAverageItemLevel") then
                local okAverage, averageItemLevel = WGRNativeSafeCall(
                    WGRDataGetAverageItemLevel,
                    dataStoreCharacter
                )
                if okAverage and WGRNativeDataGetAverageItemLevel(nativeCharacter) ~= averageItemLevel then
                    if liveAuthority then liveDrift("average_item_level") else mismatch("average_item_level") end
                end
            end

            for slotID = WGR_NATIVE_EQUIPMENT_FIRST_SLOT,
                         WGR_NATIVE_EQUIPMENT_LAST_SLOT
            do
                local okItem, item = WGRNativeSafeCall(
                    WGRDataGetInventoryItem,
                    dataStoreCharacter,
                    slotID
                )
                if okItem then
                    summary.checkedEquipmentSlots = summary.checkedEquipmentSlots + 1
                    local nativeItem = WGRNativeDataGetInventoryItem(nativeCharacter, slotID)
                    if nativeItem ~= item then
                        if liveAuthority then liveDrift("equipment") else mismatch("equipment") end
                    end
                end
            end
        end
    end

    for name in pairs(nativeCharacters) do
        if dataStoreCharacters[name] == nil then
            mismatch("extra_native")
        end
    end

    if summary.mismatchCount > 0 then
        summary.status = "MISMATCH"
    elseif summary.liveDriftCount > 0 then
        summary.status = "LIVE_DRIFT"
    else
        summary.status = "MATCH"
    end

    native.parity.last = summary
    return summary
end

function WGRNativeShadowGetRecord(name, realm)
    local native = WGRNativeDataEnsureDatabase()
    local _, key = WGRNativeCanonicalIdentity(name, realm)
    return key and native.characters[key] or nil
end

function WGRNativeShadowGetState()
    return WGRNativeDataEnsureDatabase()
end

function WGRNativeDataStoreMigrationNeeded()
    local native = WGRNativeDataEnsureDatabase()
    return tonumber(native.migration and native.migration.dataStoreImportVersion or 0)
        < WGR_NATIVE_DATASTORE_MIGRATION_VERSION
end

function WGRNativeMaybeStartOptionalDataStoreMigration()
    if not WGRNativeDataStoreMigrationNeeded() then
        return false, "already_migrated"
    end

    local started = WGRNativeShadowStartImport()
    if started then
        return true, "started"
    end

    local native = WGRNativeDataEnsureDatabase()
    return false, native.import.status or "unavailable"
end

function WGRNativeShadowStartImport()
    local native = WGRNativeDataEnsureDatabase()

    if native.import.status == "running" then
        return false
    end

    -- Force the provider seam back to DataStore while the migration/reference
    -- import is built and parity is checked.  This prevents a previously saved
    -- native-ready state from seeding itself on the next login/reload.
    native.import.status = "running"

    -- Never let migration work destabilize production WBGR. If DataStore cannot
    -- enumerate characters yet, fail closed and leave mature reads on DataStore.
    if not WGRDataProviderHas("GetCharacters")
        or not WGRDataProviderHas("GetCharacterName")
    then
        native.import.status = "provider_unavailable"
        return false
    end

    local preexistingKeys = {}
    for key in pairs(native.characters or {}) do
        preexistingKeys[key] = true
    end

    local queue, realmCount, realmMode = WGRNativeBuildImportQueue()
    local serial = (tonumber(native.import.serial) or 0) + 1

    native.import.serial = serial
    native.import.startedAt = WGRNativeNow()
    native.import.finishedAt = nil
    native.import.realmCount = realmCount
    native.import.realmMode = realmMode
    native.import.queuedCharacters = #queue
    native.import.importedCharacters = 0
    native.import.errorCount = 0
    native.import.lastError = nil

    local index = 1

    local function finish()
        WGRNativeMarkDuplicateNames(native)
        native.import.finishedAt = WGRNativeNow()
        native.import.characterCount = 0
        for _ in pairs(native.characters) do
            native.import.characterCount = native.import.characterCount + 1
        end
        -- Keep status=running through snapshot/parity so WGRDataGet* still
        -- resolves to DataStore for the reference side. Only a clean completed
        -- import activates native current-realm production reads afterward.
        WGRNativeSnapshotCurrentCharacter("shadow_import_complete")
        WGRNativeMigrateSavedIdentitySpine(native)
        WGRNativeCompareCurrentRealm(native)
        native.import.status = native.import.errorCount > 0
            and "completed_with_errors"
            or "complete"
        if native.import.status == "complete" then
            native.migration = type(native.migration) == "table"
                and native.migration
                or {}
            native.migration.dataStoreImportVersion =
                WGR_NATIVE_DATASTORE_MIGRATION_VERSION
            native.migration.dataStoreImportCompletedAt = native.import.finishedAt

            if type(WGRInvalidateCharacterIndex) == "function" then
                WGRInvalidateCharacterIndex()
            end

            -- The routing priority may have been initialized before native
            -- identity became ready. Reconcile it once more now that canonical
            -- Name-Realm state lookups are authoritative, then refresh the
            -- visible roster if it is currently open.
            if type(WGRRefreshRoutingPriorityDiscovery) == "function" then
                WGRRefreshRoutingPriorityDiscovery()
            end
            if type(WGRRefreshRosterIfOpen) == "function" then
                WGRRefreshRosterIfOpen()
            end
        end
    end

    local function processNext()
        local entry = queue[index]
        if not entry then
            finish()
            return
        end

        index = index + 1
        local ok, imported, reason = pcall(
            WGRNativeImportCharacter,
            native,
            entry,
            serial,
            preexistingKeys
        )

        if ok and imported then
            native.import.importedCharacters = native.import.importedCharacters + 1
        else
            native.import.errorCount = native.import.errorCount + 1
            native.import.lastError = tostring(
                ok and reason or imported
            )
        end

        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(0, processNext)
        else
            processNext()
        end
    end

    processNext()
    return true
end

-- Bootstrap the native current-character record first so WBGR can operate when
-- DataStore is physically absent. If DataStore is installed, a one-time optional
-- migration/reference import can seed historical offline characters, but a
-- completed migration is not repeated on every login. Separately, keep
-- the SAME native record current from Blizzard live APIs whenever the logged-in
-- character changes.
if type(CreateFrame) == "function" then
    local frame = CreateFrame("Frame")
    local liveRefreshSerial = 0

    local function scheduleLiveSnapshot(reason, delay)
        liveRefreshSerial = liveRefreshSerial + 1
        local serial = liveRefreshSerial
        local function run()
            if serial ~= liveRefreshSerial then return end
            WGRNativeSnapshotCurrentCharacter(reason)
        end

        if C_Timer and type(C_Timer.After) == "function" then
            C_Timer.After(delay or 0.20, run)
        else
            run()
        end
    end

    frame:RegisterEvent("PLAYER_LOGIN")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:RegisterEvent("PLAYER_LEVEL_UP")
    frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    frame:RegisterEvent("ACTIVE_PLAYER_SPECIALIZATION_CHANGED")
    frame:RegisterEvent("TIME_PLAYED_MSG")
    frame:RegisterEvent("PLAYER_LOGOUT")

    frame:SetScript("OnEvent", function(_, event, ...)
        if event == "PLAYER_LOGIN" then
            -- Establish live native authority before optional DataStore import.
            -- A second settled snapshot refreshes equipment/spec data after the
            -- login burst without making standalone readiness wait two seconds.
            WGRNativeSnapshotCurrentCharacter("PLAYER_LOGIN_BOOTSTRAP")
            WGRNativePlaytimeStartSession()
            scheduleLiveSnapshot("PLAYER_LOGIN_SETTLED", 0.50)

            if C_Timer and type(C_Timer.After) == "function" then
                C_Timer.After(1.50, WGRNativeMaybeStartOptionalDataStoreMigration)
                C_Timer.After(
                    WGR_NATIVE_PLAYTIME_REQUEST_DELAY,
                    WGRNativePlaytimeRequestIfMissing
                )
            else
                WGRNativeMaybeStartOptionalDataStoreMigration()
                WGRNativePlaytimeRequestIfMissing()
            end
            return
        end

        if event == "TIME_PLAYED_MSG" then
            WGRNativePlaytimeReceive(...)
            return
        end

        if event == "PLAYER_LOGOUT" then
            WGRNativePlaytimeCheckpoint(false)
            return
        end

        if event == "PLAYER_ENTERING_WORLD"
            and WGRNativePlaytimeSession.key == nil
        then
            WGRNativePlaytimeStartSession()
        end

        scheduleLiveSnapshot(event, event == "PLAYER_ENTERING_WORLD" and 0.50 or 0.20)
    end)

    if C_Timer and type(C_Timer.NewTicker) == "function" then
        C_Timer.NewTicker(
            WGR_NATIVE_PLAYTIME_CHECKPOINT_SECONDS,
            function()
                WGRNativePlaytimeCheckpoint(true)
            end
        )
    end
end
