-- tests/positions_tests.lua
-- The Positions tab sends only the module's existing chat grammar and reads
-- the cmd/error system lines back. These checks cover the command builders,
-- the reply parser and the combat rule; the real module is not needed.

return function()
    local TB = TortoiseBots
    local previous = TortoiseBotsDB.positions

    -- Builders: only words the module's parser accepts.
    assert(TB.BuildPlaceCommand("circle", "normal", "here", "all")
        == "place circle normal here all", "a full place line is built in grammar order")
    assert(TB.BuildPlaceCommand("arrow", "wide", "target", "healers")
        == "place arrow wide target healers", "target and a role build")
    assert(TB.BuildPlaceCommand("line", "tight", "cursor", "Mage")
        == "place line tight cursor Mage", "a bot name builds as the who word")
    assert(TB.BuildPlaceCommand("line", "tight", "cursor", "Alpha Gamma")
        == "place line tight cursor Alpha Gamma", "several selected names build as the who list")
    assert(TB.BuildPlaceCommand("bogus", "normal", "here", "all") == nil, "an unknown shape is refused")
    assert(TB.BuildPlaceCommand("circle", "5", "here", "all") == nil,
        "a bare numeric gap is not one of the tab's three choices")
    assert(TB.BuildRallyCommand() == "rally here", "rally here is the exact chat word")
    assert(TB.BuildFallbackCommand() == "fallback", "fallback is the exact chat word")
    assert(TB.BuildResumeCommand() == "resume", "resume is the exact chat word")
    assert(TB.BuildPlaceFollowCommand() == "place follow", "follow releases the placement")

    -- Saved choices: valid values survive, stale ones fall back.
    TortoiseBotsDB.positions = { shape = "arc", gap = "wide", who = "tanks" }
    local shape, gap, who = TB.GetPositionsSettings()
    assert(shape == "arc" and gap == "wide" and who == "tanks", "the saved choices are read back")
    TB.SetPositionsSetting("shape", "not-a-shape")
    assert(select(1, TB.GetPositionsSettings()) == "arc", "an invalid stored shape is ignored")
    TB.SetPositionsSetting("gap", "tight")
    assert(select(2, TB.GetPositionsSettings()) == "tight", "a valid gap is stored")

    -- A sent command reaches chat unchanged; then its replies fill the tab.
    local sent = {}
    local oldSend, oldCombat, oldPartyCount, oldGetTime = SendChatMessage, InCombatLockdown, GetNumPartyMembers, GetTime
    local clock = 100
    SendChatMessage = function(message, chat) table.insert(sent, { message = message, chat = chat }) end
    InCombatLockdown = function() return false end
    GetNumPartyMembers = function() return 1 end
    GetTime = function() return clock end
    local function lastToken()
        return string.match(sent[#sent] and sent[#sent].message or "", "#([%w_.:-]+)$")
    end
    local function replyLine(line)
        return line .. " #" .. tostring(lastToken())
    end

    assert(TB.SendPositionCommand("place circle normal here all") == true, "the command is sent out of combat")
    assert(string.find(sent[#sent].message, "^place circle normal here all #pos%d+$"),
        "chat receives the exact command plus a server-supported token")
    local token = lastToken()
    assert(token, "the command carries a token")
    assert(sent[#sent].chat == "PARTY", "the chat form goes to the group channel")
    TB.OnSystemMessage(replyLine("cmd-begin"))
    TB.OnSystemMessage(replyLine("cmd verb=place status=accepted bots=2 shape=circle gap=normal anchor=here"))
    TB.OnSystemMessage(replyLine("cmd bot=Mage verb=place role=ranged slot=1 pos=-14.50,-48.10,-21.85"))
    TB.OnSystemMessage(replyLine("cmd bot=Mpriest verb=place role=healer slot=2 status=refused code=liquid msg=the%20slot%20is%20in%20water"))
    TB.OnSystemMessage(replyLine("cmd-end count=4 records=4 verb=place lead=Mtank bots=2 placed=1 refused=1"))
    local feedback = TB.GetPositionFeedback()
    assert(feedback and string.find(feedback.text, "Placed 2 bot", 1, true), "the accepted head is shown")
    assert(string.find(feedback.text, "Mpriest refused (liquid)", 1, true), "the refused row names the bot and code")
    assert(string.find(feedback.text, "Placed 1, refused 1", 1, true), "the cmd-end counts are shown")

    -- Selected means the Roster tab's checked bots, expanded to names here.
    local oldSelected = TB.GetSelectedRosterNames
    TB.GetSelectedRosterNames = function() return { "Alpha", "Gamma" } end
    TB.SetPositionsSetting("shape", "circle")
    TB.SetPositionsSetting("gap", "normal")
    TB.SetPositionsSetting("who", "selected")
    assert(TB.SendPlaceCommand("here") == true, "the selected who option is sent")
    assert(string.find(sent[#sent].message, "^place circle normal here Alpha Gamma #pos%d+$"),
        "selected bots become the grammar's who list plus a token")
    TB.GetSelectedRosterNames = oldSelected
    TB.SetPositionsSetting("who", "all")

    -- A command-level error decodes the URL-encoded message.
    assert(TB.SendPositionCommand("rally here") == true, "the next command replaces the old reply state")
    TB.OnSystemMessage(replyLine("error code=not-bound cmd=cmd msg=you%20have%20no%20bound%20bots"))
    feedback = TB.GetPositionFeedback()
    assert(string.find(feedback.text, "not-bound", 1, true)
        and string.find(feedback.text, "you have no bound bots", 1, true),
        "the command error and its decoded message are shown")

    -- A cursor placement answers twice: waiting, then the placement on the ping.
    assert(TB.SendPositionCommand("place circle normal cursor all") == true, "the cursor command is sent")
    local cursorToken = lastToken()
    TB.OnSystemMessage("cmd-begin #" .. cursorToken)
    TB.OnSystemMessage("cmd verb=place status=waiting anchor=cursor shape=circle gap=normal wait=30 #" .. cursorToken)
    TB.OnSystemMessage("cmd-end count=1 records=1 verb=place pending=yes #" .. cursorToken)
    feedback = TB.GetPositionFeedback()
    assert(string.find(feedback.text, "click the minimap", 1, true), "the waiting cursor reply asks for the ping")
    -- The server's cursor wait is 35 s in the tab. A ping at 25 s starts a
    -- new completion batch; its placement rows need a fresh 20 s deadline.
    clock = 125
    TB.OnSystemMessage("cmd-begin #" .. cursorToken)
    TB.OnSystemMessage("cmd verb=place status=accepted bots=2 shape=circle gap=normal anchor=cursor #" .. cursorToken)
    TB.OnSystemMessage("cmd-end count=3 records=3 verb=place bots=2 placed=2 refused=0 #" .. cursorToken)
    feedback = TB.GetPositionFeedback()
    assert(string.find(feedback.text, "Placed 2 bot", 1, true), "a cursor completion at 25 s is not ignored")

    -- A new command is checked against its own token: the old cursor request's
    -- cancelled error must not close the new reply.
    clock = 130
    assert(TB.SendPositionCommand("place circle normal cursor all") == true, "an old cursor request is left waiting")
    local oldToken = lastToken()
    TB.OnSystemMessage("cmd-begin #" .. oldToken)
    TB.OnSystemMessage("cmd verb=place status=waiting anchor=cursor shape=circle gap=normal wait=30 #" .. oldToken)
    TB.OnSystemMessage("cmd-end count=1 records=1 verb=place pending=yes #" .. oldToken)
    assert(TB.SendPositionCommand("rally here") == true, "a newer command replaces the cursor request")
    local newToken = lastToken()
    assert(newToken ~= oldToken, "each command gets a distinct token")
    TB.OnSystemMessage("error code=cancelled cmd=cmd msg=a%20later%20command%20replaced%20this%20cursor%20request #" .. oldToken)
    TB.OnSystemMessage("cmd-begin #" .. newToken)
    TB.OnSystemMessage("cmd verb=rally status=accepted set=yes bots=2 #" .. newToken)
    TB.OnSystemMessage("cmd-end count=2 records=2 verb=rally bots=2 #" .. newToken)
    feedback = TB.GetPositionFeedback()
    assert(string.find(feedback.text, "Rally point set", 1, true),
        "the new command survives the old cursor request's cancellation")

    -- The client blocks add-on chat in combat; never fake a send.
    InCombatLockdown = function() return true end
    local count = #sent
    assert(TB.SendPositionCommand("fallback") == false, "a combat click is not sent")
    assert(#sent == count, "nothing reaches chat in combat")
    feedback = TB.GetPositionFeedback()
    assert(string.find(feedback.text, "Type this in party chat", 1, true)
        and string.find(feedback.text, "fallback", 1, true),
        "the combat path shows the exact line to type")

    -- At cursor must keep the tooltip smallButton installed; a nil SetText
    -- would erase the instructions and is rejected by the client API.
    local cursorButton
    for _, child in ipairs(TB.positionsFrame and TB.positionsFrame.children or {}) do
        if child.text == "At cursor" then cursorButton = child break end
    end
    assert(cursorButton, "the At cursor button exists")
    local oldSetText = GameTooltip.SetText
    GameTooltip.SetText = function(_, text)
        assert(text ~= nil, "GameTooltip:SetText must not receive nil")
    end
    local ok, tooltipErr = pcall(function() cursorButton.scripts.OnEnter(cursorButton) end)
    GameTooltip.SetText = oldSetText
    assert(ok, "the At cursor tooltip keeps its title: " .. tostring(tooltipErr))

    InCombatLockdown = oldCombat
    SendChatMessage = oldSend
    GetNumPartyMembers = oldPartyCount
    GetTime = oldGetTime
    TortoiseBotsDB.positions = previous

    -- The tab exists and the saved active tab accepts its name.
    assert(TB.positionsFrame and TB.tabPositions, "the Positions tab is built")
    TB.ShowTab("positions")
    assert(TB.positionsFrame:IsVisible(), "ShowTab('positions') opens it")
    assert(TortoiseBotsDB.activeTab == "positions", "the active tab is remembered")
    TB.ShowTab("actions")
end
