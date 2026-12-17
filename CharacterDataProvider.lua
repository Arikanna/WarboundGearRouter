-- Character-data provider seam.
--
-- v0.73ag keeps the mature current-realm GetCharacters() contract unchanged,
-- but adds an explicit account-wide native enumeration surface for the two
-- mature roster/index consumers.  Native handles are canonical Name-Realm
-- keys, so off-realm characters can participate without short-name aliasing.
-- v0.73bo makes DataStore optional. Native live data can bootstrap production
-- reads on its own. v0.73bt isolates mature runtime reads from DataStore once
-- native WBGR is ready; DataStore remains an optional migration/reference source
-- only while an explicit import is running.

local function WGRDataProviderGetDataStore()
    return DataStore
end

local function WGRDataProviderCurrentRealm()
    if type(GetRealmName) == "function" then
        local realm = GetRealmName()
        if realm and realm ~= "" then return realm end
    end
    if type(GetNormalizedRealmName) == "function" then
        local realm = GetNormalizedRealmName()
        if realm and realm ~= "" then return realm end
    end
    return nil
end

local function WGRDataProviderNativeReady()
    return type(WGRNativeDataProviderIsReady) == "function"
        and WGRNativeDataProviderIsReady() == true
end

local function WGRDataProviderUseNativeRealm(realm)
    -- Once native WBGR is ready, its own account database is authoritative for
    -- every realm it knows. Falling through to DataStore for an off-realm query
    -- would make runtime behavior depend on whether an optional addon happens to
    -- be installed. Explicit migration temporarily marks native as not ready.
    return WGRDataProviderNativeReady()
end

local function WGRDataProviderUseNativeHandle(character)
    -- Runtime reads are native-only after bootstrap. Unknown/legacy handles fail
    -- closed in native rather than silently reaching into DataStore. During an
    -- explicit migration native readiness is false, so DataStore handles remain
    -- usable by the migration/reference code.
    return WGRDataProviderNativeReady()
end

function WGRDataProviderGetName()
    -- Keep the provider label stable for existing parity/regression tooling.
    -- Despite the historical label, v0.73bt uses native records account-wide.
    return WGRDataProviderNativeReady()
        and "WBGRNativeSameRealm"
        or "DataStore"
end

function WGRDataProviderHas(methodName)
    -- GetRealms remains an explicit migration-only DataStore capability.
    if methodName == "GetRealms" then
        local provider = WGRDataProviderGetDataStore()
        return provider ~= nil and type(provider.GetRealms) == "function"
    end

    local nativeMethods = {
        GetCharacters = WGRNativeDataGetCharacters,
        GetCharacterName = WGRNativeDataGetCharacterName,
        GetCharacterLevel = WGRNativeDataGetCharacterLevel,
        GetCharacterClass = WGRNativeDataGetCharacterClass,
        GetInventoryItem = WGRNativeDataGetInventoryItem,
        GetActiveSpecInfo = WGRNativeDataGetActiveSpecInfo,
        GetRealPlayTime = WGRNativeDataGetRealPlayTime,
        GetAverageItemLevel = WGRNativeDataGetAverageItemLevel,
    }

    if WGRDataProviderNativeReady() then
        -- No production fallback: if native WBGR does not implement a mature
        -- provider method, report it unavailable rather than consulting DataStore.
        return type(nativeMethods[methodName]) == "function"
    end

    local provider = WGRDataProviderGetDataStore()
    return provider ~= nil and type(provider[methodName]) == "function"
end

local function WGRDataProviderCallDataStore(methodName, ...)
    local provider = WGRDataProviderGetDataStore()
    local method = provider and provider[methodName]
    if type(method) ~= "function" then return nil end
    return method(provider, ...)
end

function WGRDataGetCharacters(realm, account)
    if WGRDataProviderUseNativeRealm(realm)
        and type(WGRNativeDataGetCharacters) == "function"
    then
        return WGRNativeDataGetCharacters(realm, account)
    end
    return WGRDataProviderCallDataStore("GetCharacters", realm, account)
end

-- v0.73af: explicit account-wide roster enumeration.  This is intentionally
-- separate from WGRDataGetCharacters() so no unrelated mature consumer changes
-- semantics merely because realm-aware roster participation is being tested.
function WGRDataGetAccountCharacters(account)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetAccountCharacters) == "function"
    then
        return WGRNativeDataGetAccountCharacters(account)
    end

    -- Conservative pre-import fallback: preserve the old current-realm view.
    return WGRDataGetCharacters(nil, account) or {}
end

-- v0.73bn: Blizzard mailbox sender strings may omit the realm for same-realm
-- mail or compact spaces/punctuation in cross-realm realm names. Resolve that
-- presentation back to one canonical account character before mail systems
-- compare sender identity. Never guess when the account roster cannot prove a
-- unique match.
local function WGRDataCompactMailboxRealmToken(value)
    local s = string.lower(tostring(value or ""))
    return (s:gsub("[^%w]", ""))
end

function WGRDataResolveMailboxCharacterIdentity(identity, recipientIdentity)
    if identity == nil then return nil end

    local raw = strtrim(tostring(identity))
    if raw == "" then return nil end

    local rawName, rawRealm = raw:match("^([^%-]+)%-(.+)$")
    local wantedName = string.lower(rawName or raw)
    local wantedRealm = rawRealm and WGRDataCompactMailboxRealmToken(rawRealm) or nil

    local recipient = recipientIdentity
        or (WGRDataGetCurrentCharacterCanonicalIdentity
            and WGRDataGetCurrentCharacterCanonicalIdentity())
    local recipientRealm = recipient and tostring(recipient):match("^[^%-]+%-(.+)$") or nil
    local wantedRecipientRealm = recipientRealm
        and WGRDataCompactMailboxRealmToken(recipientRealm)
        or nil

    local matches = {}
    local accountCharacters = WGRDataGetAccountCharacters and WGRDataGetAccountCharacters() or {}
    for accountIdentity in pairs(accountCharacters or {}) do
        local canonical =
            WGRDataGetCanonicalCharacterIdentity
            and WGRDataGetCanonicalCharacterIdentity(accountIdentity)
            or tostring(accountIdentity)
        local candidateName, candidateRealm = tostring(canonical):match("^([^%-]+)%-(.+)$")
        if candidateName and candidateRealm
            and string.lower(candidateName) == wantedName
        then
            local candidateRealmToken = WGRDataCompactMailboxRealmToken(candidateRealm)
            local realmMatches = false
            if wantedRealm and wantedRealm ~= "" then
                realmMatches = candidateRealmToken == wantedRealm
            elseif wantedRecipientRealm and wantedRecipientRealm ~= "" then
                -- Blizzard normally omits the realm for same-realm inbox
                -- senders. When duplicate short names exist, constrain a bare
                -- mailbox name to the current recipient's realm rather than
                -- choosing an arbitrary account character.
                realmMatches = candidateRealmToken == wantedRecipientRealm
            else
                realmMatches = true
            end

            if realmMatches then
                matches[#matches + 1] = tostring(canonical)
            end
        end
    end

    if #matches == 1 then
        return matches[1]
    elseif #matches > 1 then
        return nil
    end

    -- Exact canonical/internal identities can still be used when account
    -- enumeration is temporarily unavailable. A compact Name-Realm mailbox
    -- presentation intentionally does not fall through here and become a new
    -- guessed identity.
    if not rawRealm then
        if WGRDataIsAmbiguousLegacyName
            and WGRDataIsAmbiguousLegacyName(raw)
        then
            return nil
        end
        return WGRDataGetCanonicalCharacterIdentity
            and WGRDataGetCanonicalCharacterIdentity(raw)
            or raw
    end

    local canonical =
        WGRDataGetCanonicalCharacterIdentity
        and WGRDataGetCanonicalCharacterIdentity(raw)
        or raw
    if canonical
        and string.lower(tostring(canonical)) ~= string.lower(raw)
    then
        return tostring(canonical)
    end

    return nil
end

-- Migration/shadow-data helper only.
function WGRDataGetRealms(account)
    return WGRDataProviderCallDataStore("GetRealms", account)
end

function WGRDataGetCharacterName(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetCharacterName(character)
    end
    return WGRDataProviderCallDataStore("GetCharacterName", character)
end

function WGRDataGetCharacterLevel(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetCharacterLevel(character)
    end
    return WGRDataProviderCallDataStore("GetCharacterLevel", character)
end

function WGRDataGetCharacterClass(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetCharacterClass(character)
    end
    return WGRDataProviderCallDataStore("GetCharacterClass", character)
end

function WGRDataGetInventoryItem(character, slotID)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetInventoryItem(character, slotID)
    end
    return WGRDataProviderCallDataStore("GetInventoryItem", character, slotID)
end

function WGRDataGetActiveSpecInfo(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetActiveSpecInfo(character)
    end
    return WGRDataProviderCallDataStore("GetActiveSpecInfo", character)
end

function WGRDataGetRealPlayTime(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetRealPlayTime(character)
    end
    return WGRDataProviderCallDataStore("GetRealPlayTime", character)
end

function WGRDataGetAverageItemLevel(character)
    if WGRDataProviderUseNativeHandle(character) then
        return WGRNativeDataGetAverageItemLevel(character)
    end
    return WGRDataProviderCallDataStore("GetAverageItemLevel", character)
end

-- Realm-aware identity helpers. Every resolved character uses canonical
-- Name-Realm internally. Presentation/address helpers decide when the realm
-- should be hidden, abbreviated, or supplied in full to Blizzard.
function WGRDataGetCharacterRoutingIdentity(character)
    if WGRDataProviderUseNativeHandle(character)
        and type(WGRNativeDataGetCharacterRoutingIdentity) == "function"
    then
        return WGRNativeDataGetCharacterRoutingIdentity(character)
    end
    return WGRDataGetCharacterName(character)
end

function WGRDataGetCharacterCanonicalIdentity(character)
    if WGRDataProviderUseNativeHandle(character)
        and type(WGRNativeDataGetCharacterCanonicalIdentity) == "function"
    then
        return WGRNativeDataGetCharacterCanonicalIdentity(character)
    end
    return WGRDataGetCharacterName(character)
end

function WGRDataCanonicalizeRoutingIdentity(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataCanonicalizeRoutingIdentity) == "function"
    then
        return WGRNativeDataCanonicalizeRoutingIdentity(identity)
    end
    return identity
end


function WGRDataGetStateIdentity(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetStateIdentity) == "function"
    then
        return WGRNativeDataGetStateIdentity(identity)
    end
    return identity
end

function WGRDataIsAmbiguousLegacyName(identity)
    return WGRDataProviderNativeReady()
        and type(WGRNativeDataIsAmbiguousLegacyName) == "function"
        and WGRNativeDataIsAmbiguousLegacyName(identity) == true
end

function WGRDataIsOffRealmRoutingIdentity(identity)
    return WGRDataProviderNativeReady()
        and type(WGRNativeDataIsOffRealmRoutingIdentity) == "function"
        and WGRNativeDataIsOffRealmRoutingIdentity(identity) == true
end

function WGRDataGetLegacyStateName(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetLegacyNameIfUnambiguous) == "function"
    then
        return WGRNativeDataGetLegacyNameIfUnambiguous(identity)
    end
    return nil
end

-- Display-only character identity. Routing/state keys must continue to use the
-- full canonical identity; this helper exists only so UI surfaces can keep
-- off-realm labels compact and same-realm labels clean.
function WGRDataFormatCharacterDisplayName(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataFormatCharacterDisplayName) == "function"
    then
        return WGRNativeDataFormatCharacterDisplayName(identity)
    end
    return identity
end

-- Realm/canonical/address helpers deliberately separate identity from presentation.
-- UI code should call WGRDataFormatCharacterDisplayName(). Operational code that
-- needs to address a character (for example, a future cross-realm mail recipient)
-- should call WGRDataGetCharacterAddress() instead of reusing the display label.
function WGRDataGetCharacterRealm(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetCharacterRealm) == "function"
    then
        return WGRNativeDataGetCharacterRealm(identity)
    end
    return nil
end

function WGRDataGetCharacterCanonicalIdentity(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetCharacterCanonicalIdentity) == "function"
    then
        return WGRNativeDataGetCharacterCanonicalIdentity(identity)
    end
    return identity
end

function WGRDataGetCurrentCharacterCanonicalIdentity()
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetCurrentCharacterCanonicalIdentity) == "function"
    then
        return WGRNativeDataGetCurrentCharacterCanonicalIdentity()
    end

    local name = type(UnitName) == "function" and UnitName("player") or nil
    local realm = nil
    if type(GetRealmName) == "function" then
        realm = GetRealmName()
    end
    if (not realm or realm == "") and type(GetNormalizedRealmName) == "function" then
        realm = GetNormalizedRealmName()
    end

    if name and name ~= "" and realm and realm ~= "" then
        return tostring(name) .. "-" .. tostring(realm)
    end

    return name
end

function WGRDataIsCurrentCharacter(identity)
    if not identity then return false end

    local current = WGRDataGetCurrentCharacterCanonicalIdentity()
    if not current then return false end

    local canonical = WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(identity)
        or identity

    return canonical ~= nil
        and string.lower(tostring(canonical)) == string.lower(tostring(current))
end

function WGRDataGetCharacterAddress(identity)
    if WGRDataProviderNativeReady()
        and type(WGRNativeDataGetCharacterAddress) == "function"
    then
        return WGRNativeDataGetCharacterAddress(identity)
    end
    return identity
end

-- Canonical per-character state helpers.  Every subsystem that persists or
-- compares a character identity should use these rather than lowercasing a
-- display/short name directly.  Legacy short-name SavedVariables are migrated
-- lazily only when the native identity layer can prove the alias is unique.
function WGRDataGetCanonicalCharacterIdentity(identity)
    if identity == nil then return nil end

    local canonical =
        WGRDataGetStateIdentity
        and WGRDataGetStateIdentity(identity)
        or (
            WGRDataCanonicalizeRoutingIdentity
            and WGRDataCanonicalizeRoutingIdentity(identity)
            or identity
        )

    if canonical == nil or tostring(canonical) == "" then
        return nil
    end

    return tostring(canonical)
end

function WGRDataGetCanonicalCharacterKey(identity)
    local canonical = WGRDataGetCanonicalCharacterIdentity(identity)
    if not canonical then return nil, nil end
    return string.lower(canonical), canonical
end

function WGRDataCharactersEqual(a, b)
    if a == nil or b == nil then return false end

    local aKey = WGRDataGetCanonicalCharacterKey(a)
    local bKey = WGRDataGetCanonicalCharacterKey(b)

    if aKey and bKey then
        return aKey == bKey
    end

    return string.lower(tostring(a)) == string.lower(tostring(b))
end

function WGRDataGetCharacterMapValue(map, identity, migrateLegacy)
    if type(map) ~= "table" or identity == nil then
        return nil, nil, nil
    end

    local key, canonical = WGRDataGetCanonicalCharacterKey(identity)
    if not key then return nil, nil, canonical end

    if map[key] ~= nil then
        return map[key], key, canonical
    end

    local legacy =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil
    local legacyKey = legacy and string.lower(tostring(legacy)) or nil

    if legacyKey
        and legacyKey ~= key
        and map[legacyKey] ~= nil
    then
        local value = map[legacyKey]
        if migrateLegacy ~= false then
            map[key] = value
            map[legacyKey] = nil
        end
        return value, key, canonical
    end

    return nil, key, canonical
end

function WGRDataSetCharacterMapValue(map, identity, value)
    if type(map) ~= "table" then return nil, nil end

    local key, canonical = WGRDataGetCanonicalCharacterKey(identity)
    if not key then return nil, canonical end

    map[key] = value

    local legacy =
        WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil
    local legacyKey = legacy and string.lower(tostring(legacy)) or nil
    if legacyKey and legacyKey ~= key then
        map[legacyKey] = nil
    end

    return key, canonical
end

function WGRDataClearCharacterMapValue(map, identity)
    if type(map) ~= "table" then return end

    local key, canonical = WGRDataGetCanonicalCharacterKey(identity)
    if key then map[key] = nil end

    local legacy =
        canonical
        and WGRDataGetLegacyStateName
        and WGRDataGetLegacyStateName(canonical)
        or nil
    local legacyKey = legacy and string.lower(tostring(legacy)) or nil
    if legacyKey and legacyKey ~= key then
        map[legacyKey] = nil
    end
end

function WGRDataGetStoredCharacterIdentity(record)
    if type(record) ~= "table" then return nil end

    if record.identity and tostring(record.identity) ~= "" then
        return WGRDataGetCanonicalCharacterIdentity(record.identity)
            or tostring(record.identity)
    end

    if record.name and record.realm
        and tostring(record.name) ~= ""
        and tostring(record.realm) ~= ""
    then
        local combined = tostring(record.name) .. "-" .. tostring(record.realm)
        return WGRDataGetCanonicalCharacterIdentity(combined) or combined
    end

    if record.name and tostring(record.name) ~= "" then
        return WGRDataGetCanonicalCharacterIdentity(record.name)
            or tostring(record.name)
    end

    return nil
end
