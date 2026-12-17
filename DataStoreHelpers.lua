-- Low-level DataStore, item-info, and transferable-item helpers.
-- Kept behavior-identical to the v0.56f monolith during extraction.

-- ============================================================
-- DATASTORE HELPERS
-- ============================================================

local WGRDataStoreCharacterIndex =
    nil

function WGRInvalidateCharacterIndex()
    WGRDataStoreCharacterIndex = nil
end

-- Scoped routing-evaluation cache. Expensive held-gear/bank scans evaluate
-- many items against the same roster. Cache DataStore reads only for the
-- duration of one consolidated scan so correctness is preserved while
-- avoiding repeated character/slot/item lookups.
local WGRRoutingEvaluationCache = nil
local WGRRoutingEvaluationCacheDepth = 0

function WGRBeginRoutingEvaluationCache()
    WGRRoutingEvaluationCacheDepth = WGRRoutingEvaluationCacheDepth + 1
    if WGRRoutingEvaluationCacheDepth == 1 then
        WGRRoutingEvaluationCache = { levels = {}, stored = {}, itemLevels = {}, specs = {}, ownedWeaponSetups = {} }
    end
end

function WGREndRoutingEvaluationCache()
    if WGRRoutingEvaluationCacheDepth <= 0 then return end
    WGRRoutingEvaluationCacheDepth = WGRRoutingEvaluationCacheDepth - 1
    if WGRRoutingEvaluationCacheDepth == 0 then
        WGRRoutingEvaluationCache = nil
    end
end

function WGRGetRoutingEvaluationCache()
    return WGRRoutingEvaluationCache
end

function WGRGetCharacterLevel(character)
    if not character then return 0 end
    local cache = WGRRoutingEvaluationCache
    if cache then
        local v = cache.levels[character]
        if v ~= nil then return v end
        v = (WGRDataProviderHas("GetCharacterLevel") and WGRDataGetCharacterLevel(character)) or 0
        cache.levels[character] = v
        return v
    end
    return (WGRDataProviderHas("GetCharacterLevel") and WGRDataGetCharacterLevel(character)) or 0
end

local function WGRBuildDataStoreCharacterIndex()
    if not WGRDataProviderHas("GetCharacters")
        or not WGRDataProviderHas("GetCharacterName")
    then
        return nil
    end

    local index = {}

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
            or WGRDataGetCharacterName(character)

        if name
            and name ~= ""
        then
            local key =
                string.lower(
                    name
                )

            if not index[key] then
                index[key] =
                    character
            end

            -- Also accept the full canonical identity as a safe alias.  This
            -- is useful for off-realm records and makes exact Name-Realm
            -- lookups deterministic without changing same-realm saved names.
            if WGRDataGetCharacterCanonicalIdentity then
                local canonical =
                    WGRDataGetCharacterCanonicalIdentity(
                        character
                    )

                if canonical
                    and canonical ~= ""
                then
                    local canonicalKey =
                        string.lower(
                            canonical
                        )

                    if not index[canonicalKey] then
                        index[canonicalKey] =
                            character
                    end
                end
            end
        end
    end

    WGRDataStoreCharacterIndex =
        index

    return index
end

function FindCharacterByName(searchName)
    if not searchName
        or searchName == ""
    then
        return nil
    end

    local resolvedName =
        WGRDataCanonicalizeRoutingIdentity
        and WGRDataCanonicalizeRoutingIdentity(searchName)
        or searchName

    local key =
        string.lower(
            resolvedName
        )

    local index =
        WGRDataStoreCharacterIndex
        or WGRBuildDataStoreCharacterIndex()

    if not index then
        return nil
    end

    local character =
        index[key]

    if character then
        return character
    end

    -- DataStore can gain characters after WGR's first lookup during
    -- login/reload. Rebuild once on a miss so newly available characters
    -- become visible without making every lookup a full roster scan.
    index =
        WGRBuildDataStoreCharacterIndex()

    return
        index
        and index[key]
        or nil
end

function GetStoredItem(character, slotID)
    if not character or not slotID then return nil end
    local cache = WGRRoutingEvaluationCache
    if cache then
        local byChar = cache.stored[character]
        if not byChar then byChar = {}; cache.stored[character] = byChar end
        if byChar[slotID] ~= nil then
            return byChar[slotID] ~= false and byChar[slotID] or nil
        end
        local item = WGRDataProviderHas("GetInventoryItem") and WGRDataGetInventoryItem(character, slotID) or nil
        byChar[slotID] = item or false
        return item
    end
    if WGRDataProviderHas("GetInventoryItem") then return WGRDataGetInventoryItem(character, slotID) end
    return nil
end

function GetItemLevel(item)
    if not item then return nil end
    local cache = WGRRoutingEvaluationCache
    local cacheKey = tostring(item)
    if cache and cache.itemLevels[cacheKey] ~= nil then
        return cache.itemLevels[cacheKey] ~= false and cache.itemLevels[cacheKey] or nil
    end

    -- DataStore inventory values represent stored equipment links.
    -- C_Item.GetDetailedItemLevelInfo() can return a scaled/current-context
    -- value for these legacy/leveling items, which is not the actual ilvl
    -- of the item the character has equipped.
    --
    -- For routing comparisons, use the item's normal item info/base ilvl.
    local itemName,
          itemLink,
          itemQuality,
          baseItemLevel =
        C_Item.GetItemInfo(item)

    if baseItemLevel
        and baseItemLevel > 0
    then
        if cache then cache.itemLevels[cacheKey] = baseItemLevel end
        return baseItemLevel
    end

    -- Legacy fallback while Blizzard still exposes the old global API.
    -- Keep it guarded so removal of the compatibility global cannot call nil.
    if GetItemInfo then
        local _, _, _, fallbackLevel =
            GetItemInfo(item)

        if fallbackLevel
            and fallbackLevel > 0
        then
            if cache then cache.itemLevels[cacheKey] = fallbackLevel end
            return fallbackLevel
        end
    end

    if cache then cache.itemLevels[cacheKey] = false end
    return nil
end

function GetInstantItemInfo(item)
    if not item
        or not C_Item
        or not C_Item.GetItemInfoInstant
    then
        return nil
    end

    local itemID,
          itemType,
          itemSubType,
          itemEquipLoc,
          icon,
          classID,
          subclassID =
        C_Item.GetItemInfoInstant(item)

    return {
        itemID = itemID,
        itemType = itemType,
        itemSubType = itemSubType,
        equipLoc = itemEquipLoc,
        classID = classID,
        subclassID = subclassID,
    }
end

function CreateItemObject(item)
    if not item or not Item then
        return nil
    end

    if type(item) == "number" then
        return Item:CreateFromItemID(item)
    end

    if type(item) == "string" then
        if item:find("|Hitem:")
            or item:find("^item:")
        then
            return Item:CreateFromItemLink(item)
        end

        local itemID = tonumber(item)

        if itemID then
            return Item:CreateFromItemID(itemID)
        end
    end

    return nil
end

function WGRGetItemID(
    item
)
    if not item then
        return nil
    end

    if type(item) == "number" then
        return item
    end

    if C_Item
        and C_Item.GetItemInfoInstant
    then
        local itemID =
            C_Item.GetItemInfoInstant(
                item
            )

        if itemID then
            return itemID
        end
    end

    return tonumber(
        tostring(item):match(
            "item:(%d+)"
        )
    )
end

function WGRItemIsIgnored(
    item
)
    InitializeDatabase()

    local itemID =
        WGRGetItemID(
            item
        )

    if not itemID then
        return false
    end

    return
        WarboundGearRouterDB.eligibleGear.ignoredItems[
            tostring(itemID)
        ]
        ~= nil
end

function WGRGetIgnoredItems()
    InitializeDatabase()

    local result = {}

    for _, entry
        in pairs(
            WarboundGearRouterDB.eligibleGear.ignoredItems
            or {}
        )
    do
        result[
            #result + 1
        ] =
            entry
    end

    table.sort(
        result,
        function(a, b)
            return
                string.lower(
                    tostring(
                        a.name
                        or a.itemID
                        or ""
                    )
                )
                <
                string.lower(
                    tostring(
                        b.name
                        or b.itemID
                        or ""
                    )
                )
        end
    )

    return result
end

function WGRSetItemIgnored(
    item,
    ignored,
    lastKnownLocation
)
    InitializeDatabase()

    local itemID =
        WGRGetItemID(
            item
        )

    if not itemID then
        return false
    end

    local key =
        tostring(itemID)

    if ignored then
        local itemName,
              itemLink =
            C_Item.GetItemInfo(
                item
            )

        local existing =
            WarboundGearRouterDB.eligibleGear.ignoredItems[
                key
            ]
            or {}

        WarboundGearRouterDB.eligibleGear.ignoredItems[
            key
        ] = {
            itemID =
                itemID,
            name =
                itemName
                or existing.name
                or (
                    "Item "
                    .. tostring(itemID)
                ),
            itemLink =
                itemLink
                or existing.itemLink
                or (
                    type(item) == "string"
                    and item
                    or nil
                ),
            lastKnownLocation =
                lastKnownLocation
                or existing.lastKnownLocation,
        }
    else
        WarboundGearRouterDB.eligibleGear.ignoredItems[
            key
        ] =
            nil
    end

    if WGRAddRecentActivity then
        local actionText =
            ignored
            and " ignored "
            or " stopped ignoring "

        local entry =
            WarboundGearRouterDB.eligibleGear.ignoredItems[
                key
            ]

        local itemName =
            (
                entry
                and entry.name
            )
            or (
                C_Item.GetItemInfo(
                    item
                )
            )
            or (
                "Item "
                .. tostring(itemID)
            )

        WGRAddRecentActivity(
            tostring(
                UnitName("player")
                or "Current character"
            )
            .. actionText
            .. tostring(itemName)
            .. ".",
            ignored
                and "ITEM_IGNORED"
                or "ITEM_UNIGNORED"
        )
    end

    if RefreshBagnonCleanupOverlays then
        RefreshBagnonCleanupOverlays()
    end

    if WGRScheduleGearFinderRefresh then
        WGRScheduleGearFinderRefresh(
            0.05
        )
    end

    if WGRRefreshIgnoredItemsUI then
        WGRRefreshIgnoredItemsUI()
    end

    return true
end

if not StaticPopupDialogs[
    "WGR_CONFIRM_UNIGNORE_ITEM"
]
then
    StaticPopupDialogs[
        "WGR_CONFIRM_UNIGNORE_ITEM"
    ] = {
        text =
            "Stop ignoring %s?\n\nLast Known Location: %s\n\nWBGR will begin routing all copies of this item again.",
        button1 =
            "Unignore",
        button2 =
            "Cancel",
        OnAccept =
            function(
                self,
                data
            )
                if data
                    and data.itemID
                then
                    WGRSetItemIgnored(
                        data.itemID,
                        false
                    )
                end
            end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

function WGRShowUnignoreItemConfirmation(
    item,
    itemName,
    lastKnownLocation
)
    local itemID =
        WGRGetItemID(
            item
        )

    if not itemID then
        return false
    end

    local ignoredEntry = nil

    for _, entry
        in ipairs(
            WGRGetIgnoredItems()
        )
    do
        if tonumber(entry.itemID)
            == tonumber(itemID)
        then
            ignoredEntry = entry
            break
        end
    end

    if not ignoredEntry then
        return false
    end

    local displayName =
        itemName
        or ignoredEntry.name
        or (
            C_Item.GetItemInfo(
                item
            )
        )
        or (
            "Item "
            .. tostring(itemID)
        )

    local displayLocation =
        lastKnownLocation
        or ignoredEntry.lastKnownLocation
        or "Unknown"

    StaticPopup_Show(
        "WGR_CONFIRM_UNIGNORE_ITEM",
        displayName,
        displayLocation,
        {
            itemID =
                itemID,
        }
    )

    return true
end

function WGRBindingAllowed(
    isWarbound,
    isBoE
)
    InitializeDatabase()

    local settings =
        WarboundGearRouterDB.eligibleGear

    return
        (isWarbound and settings.warbound)
        or (isBoE and settings.boe)
end

-- Delivery policy is intentionally separate from routing. The mature router
-- still decides WHO should receive an item; this helper answers only HOW that
-- physical copy can be moved there. Both normal routed gear and DISPOSE mail
-- use this same policy boundary so realm/binding rules cannot drift apart.
WGR_TRANSPORT_MAIL_OR_WBK = "MAIL_OR_WBK"
WGR_TRANSPORT_WBK_ONLY = "WBK_ONLY"

function WGRGetGearTransportPolicy(
    binding,
    destinationIdentity
)
    local normalized =
        string.upper(
            tostring(binding or "")
        )

    if normalized ~= "WARBAND"
        and normalized ~= "BOE"
    then
        return nil
    end

    local offRealm =
        destinationIdentity
        and WGRDataIsOffRealmRoutingIdentity
        and WGRDataIsOffRealmRoutingIdentity(destinationIdentity)
        or false

    -- A fresh Mail/To Do scan can run while the native character provider is
    -- still settling.  Do not let an explicit canonical Name-Realm identity
    -- temporarily collapse to same-realm merely because the provider cannot
    -- answer yet.  The canonical realm suffix is already sufficient to make
    -- this transport-only decision.
    if not offRealm
        and destinationIdentity
    then
        local rawIdentity =
            tostring(destinationIdentity)
        local explicitRealm =
            rawIdentity:match("^[^-]+%-(.+)$")

        if explicitRealm
            and explicitRealm ~= ""
        then
            local function NormalizeRealm(value)
                return string.lower(
                    tostring(value or "")
                    :gsub("[^%w]", "")
                )
            end

            local wantedRealm =
                NormalizeRealm(explicitRealm)
            local currentRealm =
                GetRealmName
                and NormalizeRealm(GetRealmName())
                or ""
            local normalizedCurrentRealm =
                GetNormalizedRealmName
                and NormalizeRealm(GetNormalizedRealmName())
                or ""

            if wantedRealm ~= ""
                and (
                    (currentRealm ~= "" and wantedRealm ~= currentRealm)
                    and (normalizedCurrentRealm == "" or wantedRealm ~= normalizedCurrentRealm)
                )
            then
                offRealm = true
            end
        end
    end

    if normalized == "BOE"
        and offRealm
    then
        return WGR_TRANSPORT_WBK_ONLY
    end

    return WGR_TRANSPORT_MAIL_OR_WBK
end

function WGRGearTransportAllowsMail(
    binding,
    destinationIdentity
)
    return
        WGRGetGearTransportPolicy(
            binding,
            destinationIdentity
        )
        == WGR_TRANSPORT_MAIL_OR_WBK
end

function WGRItemIsCosmetic(
    item
)
    if not item then
        return false
    end

    -- Blizzard exposes an explicit cosmetic predicate. This catches
    -- appearance-only weapon/armor items that still report ordinary
    -- weapon/armor class, subtype, and equip-location metadata.
    if C_Item
        and C_Item.IsCosmeticItem
    then
        local isCosmetic =
            C_Item.IsCosmeticItem(
                item
            )

        if isCosmetic then
            return true
        end
    end

    -- Keep the metadata checks as a fallback for older/unusual items.
    local info =
        GetInstantItemInfo(
            item
        )

    if not info then
        return false
    end

    local itemType =
        string.lower(
            tostring(
                info.itemType
                or ""
            )
        )

    local itemSubType =
        string.lower(
            tostring(
                info.itemSubType
                or ""
            )
        )

    if info.equipLoc == "INVTYPE_COSMETIC"
        or itemType == "cosmetic"
        or itemSubType == "cosmetic"
    then
        return true
    end

    local armorClassID =
        Enum
        and Enum.ItemClass
        and Enum.ItemClass.Armor
        or 4

    local cosmeticSubclassID =
        Enum
        and Enum.ItemArmorSubclass
        and Enum.ItemArmorSubclass.Cosmetic
        or 5

    return info.classID == armorClassID
        and info.subclassID == cosmeticSubclassID
end

function WGRQualityAllowed(
    itemLink
)
    InitializeDatabase()

    if WGRItemIsIgnored(
        itemLink
    )
    then
        return false
    end

    -- Cosmetic-only items are collection pieces, not gearing candidates.
    -- Exclude them centrally so Gear Finder, Gear Search snapshots, mail
    -- routing, tooltips, and overlays all agree on the same eligibility.
    if WGRItemIsCosmetic
        and WGRItemIsCosmetic(
            itemLink
        )
    then
        return false
    end

    local _, _, quality =
        C_Item.GetItemInfo(
            itemLink
        )

    if quality == nil then
        return false
    end

    return quality
        >= (
            WarboundGearRouterDB.eligibleGear.minimumQuality
            or 2
        )
end

function IsTransferableGearTooltip(
    tooltip,
    itemLink
)
    if not tooltip
        or not tooltip:IsShown()
    then
        return false
    end

    -- Cosmetic-only items are a definitive routing exclusion. Return an
    -- explicit reason so the tooltip layer does not mistake the exclusion
    -- for temporarily incomplete tooltip data and schedule RefreshData()
    -- retries while the item is hovered.
    if itemLink
        and WGRItemIsCosmetic
        and WGRItemIsCosmetic(
            itemLink
        )
    then
        return false, "COSMETIC"
    end

    -- WBGR only routes equippable gear. Quest items, consumables, decor
    -- learning items, and other usable inventory objects normally have no
    -- equip location. Treat that as a final answer instead of forcing a
    -- tooltip refresh merely because no transferable binding text was found.
    local instantInfo =
        itemLink
        and GetInstantItemInfo(
            itemLink
        )
        or nil

    if not instantInfo then
        return false, "UNRESOLVED"
    end

    -- WBGR routes wearable gear only. Some recipes/patterns, housing items,
    -- trade goods, and other non-gear can expose tooltip text that resembles
    -- an equippable result. Reject them by Blizzard item class before any
    -- binding-text inspection or retry logic. Jewelry, cloaks, trinkets,
    -- shields, off-hands, and normal armor are all Armor-class items; weapons
    -- are Weapon-class items.
    local armorClassID =
        Enum
        and Enum.ItemClass
        and Enum.ItemClass.Armor
        or 4

    local weaponClassID =
        Enum
        and Enum.ItemClass
        and Enum.ItemClass.Weapon
        or 2

    if instantInfo.classID ~= armorClassID
        and instantInfo.classID ~= weaponClassID
    then
        return false, "NON_GEAR"
    end

    local equipLoc =
        tostring(
            instantInfo.equipLoc
            or ""
        )

    if equipLoc == "" then
        return false, "NON_GEAR"
    end

    -- Item quality can briefly be unavailable while Blizzard is finishing
    -- item-data loading. That is one of the few cases where a bounded retry
    -- is still useful.
    local _, _, quality =
        C_Item.GetItemInfo(
            itemLink
        )

    if quality == nil then
        return false, "UNRESOLVED"
    end

    if not WGRQualityAllowed(
        itemLink
    )
    then
        return false, "NOT_ELIGIBLE"
    end

    local sawWarbound = false
    local sawBoE = false

    local function CheckText(
        text
    )
        if not text then
            return nil
        end

        local clean =
            tostring(text)
            :gsub("|c%x%x%x%x%x%x%x%x", "")
            :gsub("|r", "")
            :lower()

        if clean:find(
            "soulbound",
            1,
            true
        ) then
            return "SOULBOUND"
        end

        if clean:find(
            "binds when picked up",
            1,
            true
        ) then
            return "BOP"
        end

        if clean:find(
            "warbound until equipped",
            1,
            true
        ) then
            sawWarbound = true
        end

        if clean:find(
            "binds when equipped",
            1,
            true
        ) then
            sawBoE = true
        end

        return nil
    end

    -- Prefer Blizzard's structured tooltip data. Unlike named FontString
    -- scraping, this works regardless of whether the tooltip was opened by
    -- bags, Personal Bank, Warband Bank, or another standard item owner.
    if type(tooltip.GetTooltipData)
        == "function"
    then
        local ok,
              data =
            pcall(
                tooltip.GetTooltipData,
                tooltip
            )

        if ok
            and data
            and data.lines
        then
            if TooltipUtil
                and TooltipUtil.SurfaceArgs
            then
                pcall(
                    TooltipUtil.SurfaceArgs,
                    data
                )
            end

            for _, line
                in ipairs(
                    data.lines
                )
            do
                if TooltipUtil
                    and TooltipUtil.SurfaceArgs
                then
                    pcall(
                        TooltipUtil.SurfaceArgs,
                        line
                    )
                end

                for _, text
                    in ipairs({
                        line.leftText,
                        line.rightText,
                    })
                do
                    local bindingResult =
                        CheckText(
                            text
                        )

                    if bindingResult
                        == "SOULBOUND"
                        or bindingResult
                            == "BOP"
                    then
                        -- These are definitive routing exclusions, not
                        -- temporary tooltip-data misses.
                        return false, bindingResult
                    end
                end
            end

            if sawWarbound
                or sawBoE
            then
                return
                    WGRBindingAllowed(
                        sawWarbound,
                        sawBoE
                    ),
                    "BINDING_RESOLVED"
            end

            return false, "UNRESOLVED"
        end
    end

    -- Compatibility fallback for older/custom tooltip implementations.
    local tooltipName =
        tooltip:GetName()

    if not tooltipName then
        return false
    end

    local numLines =
        tooltip:NumLines()
        or 0

    for i = 1, numLines do
        local leftLine =
            _G[
                tooltipName
                .. "TextLeft"
                .. i
            ]

        local rightLine =
            _G[
                tooltipName
                .. "TextRight"
                .. i
            ]

        for _, text
            in ipairs({
                leftLine
                    and leftLine:GetText(),
                rightLine
                    and rightLine:GetText(),
            })
        do
            local bindingResult =
                CheckText(
                    text
                )

            if bindingResult
                == "SOULBOUND"
                or bindingResult
                    == "BOP"
            then
                -- Same definitive exclusion for compatibility tooltip parsing.
                return false, bindingResult
            end
        end
    end

    if sawWarbound
        or sawBoE
    then
        return
            WGRBindingAllowed(
                sawWarbound,
                sawBoE
            ),
            "BINDING_RESOLVED"
    end

    return false, "UNRESOLVED"
end

function GetHoveredItem()
    if not GameTooltip
        or not GameTooltip:IsShown()
    then
        return nil
    end

    local _, itemLink = GameTooltip:GetItem()

    return itemLink
end
