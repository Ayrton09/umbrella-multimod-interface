#pragma semicolon 1
#include <sourcemod>
#include <sdktools>
#include <multicolors>

#undef REQUIRE_PLUGIN
#include <adminmenu>
#define REQUIRE_PLUGIN

#define PLUGIN_NAME "Umbrella Multimod Interface (UMI)"
#define PLUGIN_VERSION "1.4.2"
#define CHAT_PREFIX "{lightblue}[UMI] {default}"
#define MIN_MAP_CHANGE_DELAY 3.0
#define SOUND_START_DEFAULT "admin_plugin/actions/startyourvoting.mp3"
#define SOUND_WIN_DEFAULT "admin_plugin/actions/endofvote.mp3"
#define SOUND_START_LEGACY "ui/beep07.wav"
#define SOUND_WIN_LEGACY "ui/achievement_earned.wav"
#define UMI_CONFIG_PATH "cfg/sourcemod/umbrella_multimod_interface.cfg"
#define UMI_CONFIG_TEMP_PATH "cfg/sourcemod/umbrella_multimod_interface.cfg.tmp"
#define UMI_CONFIG_BACKUP_PATH "cfg/sourcemod/umbrella_multimod_interface.cfg.bak"
#define MAX_TIEBREAK_OPTIONS 16
#define EXPIRED_CHECKS_BEFORE_VOTE 6 // Timer_CheckTime runs every 10 seconds

public Plugin myinfo = {
    name = PLUGIN_NAME,
    author = "Ayrton09",
    description = "Advanced Multi-Mod Voting System (Ultimate Edition)",
    version = PLUGIN_VERSION
};

// --- Memoria ---
StringMap g_smGroupMaps;
ArrayList g_alGroupNames;
StringMap g_smMapToGroup;
StringMap g_smMapDisplay;
StringMap g_smMapWorkshopId;
StringMap g_smMapWorkshopMap;
StringMap g_smGroupMinPlayers;
StringMap g_smGroupMaxPlayers;
StringMap g_smGroupExec;
StringMap g_smMapExec; // Keyed by "group/map": a map can be in several categories
StringMap g_smSetSounds; // Sounds of umi_sound_set, by event name or second
StringMap g_smPlayerNoms;
ArrayList g_alMapHistory;
ArrayList g_alCurrentVoteOptions;
char g_sAdminSelectedMap[MAXPLAYERS + 1][64];
char g_sAdminSelectedGroup[MAXPLAYERS + 1][64];

// --- Estado ---
bool g_bVoteActive = false;
bool g_bChangeOnRoundEnd = false;
bool g_bMapChangeScheduled = false;
bool g_bPhase1TieBreakActive = false;
bool g_bPhase2TieBreakActive = false;
int g_iPhase1TieBreakRounds = 0;
int g_iPhase2TieBreakRounds = 0;
Handle g_hPhase2Timer = null;
Handle g_hWarningTimer = null;
int g_iWarningLeft = 0;
Handle g_hMapJumpTimer = null;
int g_iVotesRTV = 0;
bool g_bPlayerRTVd[MAXPLAYERS + 1];
char g_sWinningGroup[64];
char g_sNextMap[64];
char g_sNextMapTarget[64];
char g_sNextGroup[64]; // Survives the map change, see ExecuteMapConfigs()
char g_sNextWorkshopId[32];
bool g_bNextMapIsWorkshop = false;
char g_sPrevNextMap[64];
bool g_bHasPrevNextMap = false;
int g_iExtendCount = 0;
int g_iTriggerType = 0;
float g_fMapStartTime = 0.0;
float g_fRTVCooldownStart = -1.0;
int g_iExpiredChecks = 0;
bool g_bAutoVoteFired = false;
bool g_bSoundsReady = false;
EngineVersion g_GameEngine;

// --- Admin Menu ---
TopMenu g_hTopMenu;

// --- ConVars ---
ConVar g_cvRTVRatio, g_cvVoteTime, g_cvActionRTV, g_cvActionAuto, g_cvHistory, g_cvExtTime, g_cvMaxExt, g_cvMaxMaps, g_cvRTVDelay, g_cvTieBreakEnable, g_cvSoundStart, g_cvSoundWin;
ConVar g_cvTieBreakTime, g_cvTieBreakMaxRounds, g_cvTieBreakAnnounce, g_cvTieBreakSound, g_cvDebug, g_cvStrictMapValidation, g_cvEmptySkipVote, g_cvRTVMinPlayers, g_cvSortMaps, g_cvRTVCooldown, g_cvVoteDuration, g_cvRTVEnable, g_cvNominateEnable;
ConVar g_cvVoteWarning, g_cvWarningDisplay, g_cvSoundSet;
Handle g_hHudSync = null; // Stays null in games without HUD text

public void OnPluginStart() {
    LoadTranslations("umi_multimod.phrases");
    g_GameEngine = GetEngineVersion();

    g_smGroupMaps = new StringMap();
    g_alGroupNames = new ArrayList(ByteCountToCells(64));
    g_smMapToGroup = new StringMap();
    g_smMapDisplay = new StringMap();
    g_smMapWorkshopId = new StringMap();
    g_smMapWorkshopMap = new StringMap();
    g_smGroupMinPlayers = new StringMap();
    g_smGroupMaxPlayers = new StringMap();
    g_smGroupExec = new StringMap();
    g_smMapExec = new StringMap();
    g_smSetSounds = new StringMap();
    g_smPlayerNoms = new StringMap();
    g_hHudSync = CreateHudSynchronizer();
    g_alMapHistory = new ArrayList(ByteCountToCells(64));
    g_alCurrentVoteOptions = new ArrayList(ByteCountToCells(64));

    RegConsoleCmd("sm_nominate", Cmd_Nominate);
    RegConsoleCmd("sm_rtv", Cmd_RTV);
    RegConsoleCmd("sm_unrtv", Cmd_UnRTV);
    RegConsoleCmd("sm_nomlist", Cmd_NomList);
    RegAdminCmd("sm_umi_force", Cmd_AdminForce, ADMFLAG_CHANGEMAP, "Starts the UMI map vote.");
    RegAdminCmd("sm_umi_reload", Cmd_AdminReload, ADMFLAG_CONFIG, "Reloads configs/umi_mapcycle.txt.");

    AddCommandListener(Listener_Chat, "say");
    AddCommandListener(Listener_Chat, "say_team");

    if (g_GameEngine == Engine_TF2) {
        HookEventEx("teamplay_round_win", Event_RoundEnd, EventHookMode_PostNoCopy);
    } else {
        HookEventEx("round_end", Event_RoundEnd);
        if (g_GameEngine == Engine_CSGO) {
            HookEventEx("cs_win_panel_match", Event_RoundEnd, EventHookMode_PostNoCopy);
        }
    }

    g_cvRTVEnable = CreateConVar("umi_rtv_enable", "1", "Player RTV (!rtv and !unrtv). 0 = disabled, 1 = enabled.", _, true, 0.0, true, 1.0);
    g_cvNominateEnable = CreateConVar("umi_nominate_enable", "1", "Player nominations (!nominate and !nomlist). 0 = disabled, 1 = enabled.", _, true, 0.0, true, 1.0);
    g_cvRTVEnable.AddChangeHook(OnRTVEnableChanged);
    g_cvNominateEnable.AddChangeHook(OnNominateEnableChanged);
    g_cvRTVRatio = CreateConVar("umi_rtv_ratio", "0.5", "RTV ratio required to pass (0.5 = 50%% of real players). Recommended: 0.50-0.66.", _, true, 0.05, true, 1.0);
    g_cvVoteTime = CreateConVar("umi_vote_start_time", "3.0", "Auto-vote trigger time in minutes before map end. 0 disables the time-based trigger.", _, true, 0.0, true, 60.0);
    g_cvActionRTV = CreateConVar("umi_action_rtv", "1", "Map change behavior after RTV vote win. 0 = instant change, 1 = change at round end.", _, true, 0.0, true, 1.0);
    g_cvActionAuto = CreateConVar("umi_action_auto", "1", "Map change behavior after auto vote win. 0 = instant change, 1 = change at round end.", _, true, 0.0, true, 1.0);
    g_cvHistory = CreateConVar("umi_history_size", "10", "Recent map history size excluded from nominations and phase 2 options. 0 disables history exclusion.", _, true, 0.0, true, 100.0);
    g_cvExtTime = CreateConVar("umi_extend_time", "15", "Minutes added when Extend Map wins or admin forces an extension.", _, true, 1.0, true, 180.0);
    g_cvMaxExt = CreateConVar("umi_extend_limit", "2", "Max number of extensions allowed per map. 0 disables Extend Map option.", _, true, 0.0, true, 20.0);
    g_cvMaxMaps = CreateConVar("umi_max_options", "6", "Max map options shown in phase 2 vote (filled with nominations first, then random maps).", _, true, 2.0, true, 10.0);
    g_cvRTVMinPlayers = CreateConVar("umi_rtv_min_players", "0", "Minimum human players in game for !rtv to be allowed. 0 = no minimum.", _, true, 0.0, true, 64.0);
    g_cvRTVDelay = CreateConVar("umi_rtv_delay", "2.0", "Minutes after map start before players can use !rtv.", _, true, 0.0, true, 60.0);
    g_cvRTVCooldown = CreateConVar("umi_rtv_cooldown", "0", "Minutes before !rtv can be used again after a vote ends in Extend Map or is canceled by an admin. 0 = no wait.", _, true, 0.0, true, 60.0);
    g_cvVoteDuration = CreateConVar("umi_vote_duration", "20", "Seconds each vote phase stays open. Tie-breaks use umi_tiebreak_time.", _, true, 5.0, true, 60.0);
    g_cvVoteWarning = CreateConVar("umi_vote_warning", "0", "Seconds of countdown before a vote starts, for example 10. 0 = no countdown.", _, true, 0.0, true, 60.0);
    g_cvWarningDisplay = CreateConVar("umi_vote_warning_display", "center", "Where the countdown is shown, one or more separated by spaces: chat (one message at the start), center, hint, hud (updated every second). none = no text, only the sounds.");
    g_cvTieBreakEnable = CreateConVar("umi_tiebreak_enable", "1", "Tie-break support for first-place ties. 0 = disabled (random fallback), 1 = enabled.", _, true, 0.0, true, 1.0);
    g_cvTieBreakTime = CreateConVar("umi_tiebreak_time", "15", "Tie-break vote duration in seconds.", _, true, 5.0, true, 60.0);
    g_cvTieBreakMaxRounds = CreateConVar("umi_tiebreak_max_rounds", "1", "Maximum tie-break rounds before forced random fallback. 0 = no tie-break rounds.", _, true, 0.0, true, 5.0);
    g_cvTieBreakAnnounce = CreateConVar("umi_tiebreak_announce", "1", "Announce tie-break and random tie fallback in chat. 0 = no, 1 = yes.", _, true, 0.0, true, 1.0);
    g_cvTieBreakSound = CreateConVar("umi_tiebreak_sound", "", "Tie-break start sound path. Leave empty to reuse umi_sound_start.");
    g_cvDebug = CreateConVar("umi_debug", "0", "Verbose debug logs in server console/logs. 0 = disabled, 1 = enabled.", _, true, 0.0, true, 1.0);
    g_cvStrictMapValidation = CreateConVar("umi_strict_map_validation", "1", "Strict map validation for mapcycle and nominations. 1 = strict (ignore maps that fail IsMapValid), 0 = soft (allow them).", _, true, 0.0, true, 1.0);
    g_cvEmptySkipVote = CreateConVar("umi_empty_skip_vote", "1", "Skip the time-based vote while no human players are in game. 1 = skip (the game resets the map clock when players join), 0 = vote anyway and change to a random map.", _, true, 0.0, true, 1.0);
    g_cvSortMaps = CreateConVar("umi_sort_maps", "1", "Map order in the nomination and admin menus. 0 = mapcycle file order, 1 = alphabetical by displayed name.", _, true, 0.0, true, 1.0);
    g_cvSoundSet = CreateConVar("umi_sound_set", "", "Sound set from configs/umi_sounds.cfg: tf2, metrocop, overwatch or your own. Adds a voice to the countdown, so it needs umi_vote_warning above 0. Leave empty for none.");
    g_cvSoundStart = CreateConVar("umi_sound_start", SOUND_START_DEFAULT, "Sound path played when votes start (phase 1, phase 2, or fallback tie-break).");
    g_cvSoundWin = CreateConVar("umi_sound_win", SOUND_WIN_DEFAULT, "Sound path played when a map winner is decided.");

    g_cvSoundStart.AddChangeHook(OnSoundSettingChanged);
    g_cvSoundWin.AddChangeHook(OnSoundSettingChanged);
    g_cvTieBreakSound.AddChangeHook(OnSoundSettingChanged);
    g_cvSoundSet.AddChangeHook(OnSoundSettingChanged);
    g_cvVoteWarning.AddChangeHook(OnSoundSettingChanged);

    AutoExecConfig(true, "umbrella_multimod_interface");

    TopMenu topmenu;
    if (LibraryExists("adminmenu") && ((topmenu = GetAdminTopMenu()) != null)) {
        OnAdminMenuReady(topmenu);
    }
}

// Votes and nominations made before turning a feature off must not count later.
public void OnRTVEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue) {
    if (!convar.BoolValue) {
        ResetRTVState();
    }
}

public void OnNominateEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue) {
    if (!convar.BoolValue) {
        g_smPlayerNoms.Clear();
    }
}

// Covers changes during the map and in the cfg files run by "exec", which come
// after OnConfigsExecuted().
public void OnSoundSettingChanged(ConVar convar, const char[] oldValue, const char[] newValue) {
    if (g_bSoundsReady) {
        PrepareSounds();
    }
}

public void OnConfigsExecuted() {
    // Parsed here and not in OnMapStart: on the first map after a server start
    // the ConVars still have their defaults there.
    ReloadMapcycle();
    PushCurrentMapToHistory();
    ExecuteMapConfigs();

    MigrateLegacySoundDefaults();
    RepairGeneratedSoundConfig();
    PrepareSounds();
    g_bSoundsReady = true;
}

void MigrateLegacySoundDefaults() {
    char sound[PLATFORM_MAX_PATH];

    g_cvSoundStart.GetString(sound, sizeof(sound));
    if (StrEqual(sound, SOUND_START_LEGACY, false)) {
        g_cvSoundStart.SetString(SOUND_START_DEFAULT, false, false);
    }

    g_cvSoundWin.GetString(sound, sizeof(sound));
    if (StrEqual(sound, SOUND_WIN_LEGACY, false)) {
        g_cvSoundWin.SetString(SOUND_WIN_DEFAULT, false, false);
    }
}

void RepairGeneratedSoundConfig() {
    if (!FileExists(UMI_CONFIG_PATH)) {
        return;
    }

    // Read-only probe first: there is nothing to do on the vast majority of
    // map changes, so do not rewrite the whole file every time.
    File probe = OpenFile(UMI_CONFIG_PATH, "rt");
    if (probe == null) {
        return;
    }

    bool needsRepair = false;
    char line[512];
    while (probe.ReadLine(line, sizeof(line))) {
        if (StrContains(line, SOUND_START_LEGACY, false) != -1 || StrContains(line, SOUND_WIN_LEGACY, false) != -1) {
            needsRepair = true;
            break;
        }
    }
    delete probe;

    if (!needsRepair) {
        return;
    }

    File input = OpenFile(UMI_CONFIG_PATH, "rt");
    if (input == null) {
        return;
    }

    File output = OpenFile(UMI_CONFIG_TEMP_PATH, "wt");
    if (output == null) {
        delete input;
        return;
    }

    while (input.ReadLine(line, sizeof(line))) {
        ReplaceString(line, sizeof(line), "\r", "");
        ReplaceString(line, sizeof(line), "\n", "");
        ReplaceString(line, sizeof(line), SOUND_START_LEGACY, SOUND_START_DEFAULT, false);
        ReplaceString(line, sizeof(line), SOUND_WIN_LEGACY, SOUND_WIN_DEFAULT, false);
        output.WriteLine("%s", line);
    }

    delete input;
    delete output;

    // Keep the original around until the replacement is actually in place.
    DeleteFile(UMI_CONFIG_BACKUP_PATH);
    if (!RenameFile(UMI_CONFIG_BACKUP_PATH, UMI_CONFIG_PATH)) {
        LogError("UMI: Could not back up the generated config; sound defaults left untouched.");
        DeleteFile(UMI_CONFIG_TEMP_PATH);
        return;
    }

    if (!RenameFile(UMI_CONFIG_PATH, UMI_CONFIG_TEMP_PATH)) {
        LogError("UMI: Could not update generated config sound defaults; restoring backup.");
        DeleteFile(UMI_CONFIG_TEMP_PATH);
        RenameFile(UMI_CONFIG_PATH, UMI_CONFIG_BACKUP_PATH);
        return;
    }

    DeleteFile(UMI_CONFIG_BACKUP_PATH);
}

public void OnLibraryRemoved(const char[] name) {
    if (StrEqual(name, "adminmenu")) {
        g_hTopMenu = null;
    }
}

public void OnAdminMenuReady(Handle aTopMenu) {
    TopMenu topmenu = TopMenu.FromHandle(aTopMenu);
    if (g_hTopMenu == topmenu) {
        return;
    }

    g_hTopMenu = topmenu;

    TopMenuObject obj_umi = g_hTopMenu.AddCategory("umi_menu", AdminMenu_UMI, "sm_umi_menu", ADMFLAG_CHANGEMAP);
    if (obj_umi != INVALID_TOPMENUOBJECT) {
        g_hTopMenu.AddItem("umi_force", AdminMenu_UMI_Items, obj_umi, "sm_umi_force", ADMFLAG_CHANGEMAP);
        g_hTopMenu.AddItem("umi_setnext", AdminMenu_UMI_Items, obj_umi, "sm_umi_setnext", ADMFLAG_CHANGEMAP);
        g_hTopMenu.AddItem("umi_cancel", AdminMenu_UMI_Items, obj_umi, "sm_umi_cancel", ADMFLAG_CHANGEMAP);
        g_hTopMenu.AddItem("umi_extend", AdminMenu_UMI_Items, obj_umi, "sm_umi_extend", ADMFLAG_CHANGEMAP);
        g_hTopMenu.AddItem("umi_abort", AdminMenu_UMI_Items, obj_umi, "sm_umi_abort", ADMFLAG_CHANGEMAP);
        g_hTopMenu.AddItem("umi_reload", AdminMenu_UMI_Items, obj_umi, "sm_umi_reload", ADMFLAG_CONFIG);
    }
}

public void AdminMenu_UMI(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayTitle || action == TopMenuAction_DisplayOption) {
        Format(buffer, maxlength, "%T", "Admin_Menu_Title", param);
    }
}

public void AdminMenu_UMI_Items(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength) {
    if (action == TopMenuAction_DisplayOption) {
        char name[64];
        topmenu.GetObjName(object_id, name, sizeof(name));

        if (StrEqual(name, "umi_force")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_Force", param);
        } else if (StrEqual(name, "umi_setnext")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_SetNext", param);
        } else if (StrEqual(name, "umi_cancel")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_Cancel", param);
        } else if (StrEqual(name, "umi_extend")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_Extend", param, g_cvExtTime.IntValue);
        } else if (StrEqual(name, "umi_abort")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_AbortNext", param);
        } else if (StrEqual(name, "umi_reload")) {
            Format(buffer, maxlength, "%T", "Admin_Menu_Reload", param);
        }
    } else if (action == TopMenuAction_SelectOption) {
        char name[64];
        topmenu.GetObjName(object_id, name, sizeof(name));

        if (StrEqual(name, "umi_force")) {
            char error[32];
            if (!ForceVote(error, sizeof(error))) {
                CPrintToChat(param, "%s%T", CHAT_PREFIX, error, param);
            }
        } else if (StrEqual(name, "umi_setnext")) {
            ShowAdminSetNextGroupMenu(param);
        } else if (StrEqual(name, "umi_cancel")) {
            if (g_bVoteActive) {
                CancelVoteMenu();
                ResetVoteFlowState();
                g_fRTVCooldownStart = GetGameTime();
                for (int i = 1; i <= MaxClients; i++) {
                    if (IsClientInGame(i) && !IsFakeClient(i)) {
                        CPrintToChat(i, "%s%T", CHAT_PREFIX, "Admin_Action_Canceled", i);
                    }
                }
            } else {
                CPrintToChat(param, "%s%T", CHAT_PREFIX, "Admin_Error_NoVote", param);
            }
        } else if (StrEqual(name, "umi_extend")) {
            ExtendCurrentMap();
            for (int i = 1; i <= MaxClients; i++) {
                if (IsClientInGame(i) && !IsFakeClient(i)) {
                    CPrintToChat(i, "%s%T", CHAT_PREFIX, "Admin_Action_Extended", i, g_cvExtTime.IntValue);
                }
            }
        } else if (StrEqual(name, "umi_abort")) {
            if (g_bChangeOnRoundEnd || !StrEqual(g_sNextMap, "")) {
                if (g_bVoteActive) {
                    CancelVoteMenu();
                }
                ResetVoteFlowState();
                CancelScheduledMapJump();
                ClearNextMapSelection();
                RestorePreviousNextMap();
                for (int i = 1; i <= MaxClients; i++) {
                    if (IsClientInGame(i) && !IsFakeClient(i)) {
                        CPrintToChat(i, "%s%T", CHAT_PREFIX, "Admin_Action_Aborted", i);
                    }
                }
            } else {
                CPrintToChat(param, "%s%T", CHAT_PREFIX, "Admin_Error_NoNextMap", param);
            }
        } else if (StrEqual(name, "umi_reload")) {
            CPrintToChat(param, "%s%T", CHAT_PREFIX, ReloadMapcycle() ? "Admin_Action_Reloaded" : "No_Groups_Loaded", param);
        }
    }
}

// On failure, error receives the phrase that explains it.
bool ForceVote(char[] error, int maxlen) {
    if (g_bVoteActive || IsVoteInProgress()) {
        strcopy(error, maxlen, "Admin_Error_VoteActive");
        return false;
    }

    if (g_bChangeOnRoundEnd || !StrEqual(g_sNextMap, "")) {
        CancelScheduledMapJump();
        DropNextMap();
    }

    if (!StartVote(3)) {
        strcopy(error, maxlen, "No_Groups_Loaded");
        return false;
    }
    return true;
}

// Returns false when no category could be loaded.
bool ReloadMapcycle() {
    ClearCache();
    ParseCycle();
    return g_alGroupNames.Length > 0;
}

public Action Cmd_AdminForce(int client, int args) {
    char error[32];
    if (ForceVote(error, sizeof(error))) {
        CReplyToCommand(client, "%s%T", CHAT_PREFIX, "Admin_Action_Forced", client);
    } else {
        CReplyToCommand(client, "%s%T", CHAT_PREFIX, error, client);
    }
    return Plugin_Handled;
}

public Action Cmd_AdminReload(int client, int args) {
    CReplyToCommand(client, "%s%T", CHAT_PREFIX, ReloadMapcycle() ? "Admin_Action_Reloaded" : "No_Groups_Loaded", client);
    return Plugin_Handled;
}

// Adds umi_extend_time to the map. When the limit already ran out, the overrun
// is added too, otherwise the extended map could still be out of time.
void ExtendCurrentMap() {
    int seconds = g_cvExtTime.IntValue * 60;
    int timelimit, timeleft;
    g_bAutoVoteFired = false;

    // Without a limit there is nothing to extend, and adding time would set
    // one that may already have passed.
    if (!GetMapTimeLimit(timelimit) || timelimit <= 0) {
        return;
    }

    if (GetMapTimeLeft(timeleft) && timeleft < 0) {
        seconds += RoundToCeil(float(-timeleft) / 60.0) * 60;
    }
    ExtendMapTimeLimit(seconds);
}

void PrepareSounds() {
    LoadSoundSet();

    char sound[PLATFORM_MAX_PATH];
    GetEventSound("start", g_cvSoundStart, sound, sizeof(sound));
    PrepareSound(sound);
    GetEventSound("win", g_cvSoundWin, sound, sizeof(sound));
    PrepareSound(sound);
    GetEventSound("tiebreak", g_cvTieBreakSound, sound, sizeof(sound));
    PrepareSound(sound);

    int seconds = g_cvVoteWarning.IntValue;
    if (seconds > 0 && g_smSetSounds.GetString("warning", sound, sizeof(sound))) {
        PrepareSound(sound);
    }
    for (int i = 1; i <= seconds; i++) {
        if (GetCountdownSound(i, sound, sizeof(sound))) {
            PrepareSound(sound);
        }
    }
}

void LoadSoundSet() {
    g_smSetSounds.Clear();

    char set[64], path[PLATFORM_MAX_PATH];
    g_cvSoundSet.GetString(set, sizeof(set));
    TrimString(set);
    if (set[0] == '\0') {
        return;
    }

    BuildPath(Path_SM, path, sizeof(path), "configs/umi_sounds.cfg");
    KeyValues kv = new KeyValues("umi_sounds");
    if (!kv.ImportFromFile(path)) {
        LogError("UMI: Could not load sound sets file: %s", path);
        delete kv;
        return;
    }

    if (!kv.JumpToKey(set)) {
        LogError("UMI: Sound set '%s' (umi_sound_set) is not in configs/umi_sounds.cfg.", set);
        delete kv;
        return;
    }

    LoadSetSound(kv, set, "warning");
    LoadSetSound(kv, set, "start");
    LoadSetSound(kv, set, "win");
    LoadSetSound(kv, set, "tiebreak");
    if (kv.JumpToKey("countdown")) {
        char key[8];
        for (int i = 1; i <= 60; i++) {
            IntToString(i, key, sizeof(key));
            LoadSetSound(kv, set, key);
        }
    }
    delete kv;
}

void LoadSetSound(KeyValues kv, const char[] set, const char[] key) {
    char sound[PLATFORM_MAX_PATH], path[PLATFORM_MAX_PATH];
    kv.GetString(key, sound, sizeof(sound), "");
    if (sound[0] == '\0') {
        return;
    }

    Format(path, sizeof(path), "sound/%s", sound);
    if (!FileExists(path, true)) {
        LogError("UMI: Sound '%s' (\"%s\" in sound set '%s') was not found.", path, key, set);
        return;
    }
    g_smSetSounds.SetString(key, sound);
}

// The sound set wins over the ConVar.
void GetEventSound(const char[] key, ConVar fallback, char[] sound, int maxlen) {
    if (!g_smSetSounds.GetString(key, sound, maxlen)) {
        fallback.GetString(sound, maxlen);
    }
}

// Returns false when this second of the countdown has no sound.
bool GetCountdownSound(int seconds, char[] sound, int maxlen) {
    char key[8];
    IntToString(seconds, key, sizeof(key));
    return g_smSetSounds.GetString(key, sound, maxlen);
}

void PrepareSound(const char[] sound) {
    if (sound[0] == '\0') {
        return;
    }

    PrecacheSound(sound, true);
    char path[PLATFORM_MAX_PATH];
    Format(path, sizeof(path), "sound/%s", sound);
    // Only loose files: the ones inside the game's own packages are not found
    // here, and players already have them.
    if (FileExists(path)) {
        AddFileToDownloadsTable(path);
    }
}

void PlaySoundToPlayers(const char[] sound) {
    if (sound[0] == '\0') {
        return;
    }

    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            EmitSoundToClient(i, sound);
        }
    }
}

void PlayVoteSound(int type) {
    char sound[PLATFORM_MAX_PATH];
    if (type == 1) {
        GetEventSound("start", g_cvSoundStart, sound, sizeof(sound));
    } else {
        GetEventSound("win", g_cvSoundWin, sound, sizeof(sound));
    }
    PlaySoundToPlayers(sound);
}

void PlayTieBreakSound() {
    char sound[PLATFORM_MAX_PATH];
    GetEventSound("tiebreak", g_cvTieBreakSound, sound, sizeof(sound));
    if (sound[0] == '\0') {
        PlayVoteSound(1);
        return;
    }
    PlaySoundToPlayers(sound);
}

void DebugLog(const char[] fmt, any ...) {
    if (!g_cvDebug.BoolValue) {
        return;
    }

    char buffer[256];
    VFormat(buffer, sizeof(buffer), fmt, 2);
    LogMessage("UMI DEBUG: %s", buffer);
}

void CapturePreviousNextMap() {
    if (g_bHasPrevNextMap) {
        return;
    }

    char previous[64];
    if (!GetNextMap(previous, sizeof(previous)) || previous[0] == '\0') {
        GetCurrentMap(previous, sizeof(previous));
    }

    strcopy(g_sPrevNextMap, sizeof(g_sPrevNextMap), previous);
    g_bHasPrevNextMap = true;
    DebugLog("Captured previous nextmap: '%s'.", g_sPrevNextMap);
}

void ClearPreviousNextMap() {
    g_bHasPrevNextMap = false;
    g_sPrevNextMap[0] = '\0';
}

void RestorePreviousNextMap() {
    g_sNextGroup[0] = '\0';
    if (!g_bHasPrevNextMap) {
        return;
    }

    if (!SetNextMap(g_sPrevNextMap)) {
        LogError("UMI: Failed to restore previous nextmap '%s'.", g_sPrevNextMap);
    } else {
        DebugLog("Restored previous nextmap: '%s'.", g_sPrevNextMap);
    }
    ClearPreviousNextMap();
}

public void OnMapStart() {
    ClearCache();
    PrepareSounds();

    g_bVoteActive = false;
    g_bChangeOnRoundEnd = false;
    g_bMapChangeScheduled = false;
    g_hWarningTimer = null;
    g_hPhase2Timer = null;
    g_hMapJumpTimer = null;
    g_bPhase1TieBreakActive = false;
    g_bPhase2TieBreakActive = false;
    g_iPhase1TieBreakRounds = 0;
    g_iPhase2TieBreakRounds = 0;
    ClearPreviousNextMap();
    g_iVotesRTV = 0;
    g_iExtendCount = 0;
    g_bAutoVoteFired = false;
    g_fMapStartTime = GetGameTime();
    g_fRTVCooldownStart = -1.0;
    g_iExpiredChecks = 0;

    for (int i = 1; i <= MaxClients; i++) {
        g_bPlayerRTVd[i] = false;
    }

    ClearNextMapSelection();
    strcopy(g_sWinningGroup, sizeof(g_sWinningGroup), "");

    CreateTimer(10.0, Timer_CheckTime, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd() {
    g_bSoundsReady = false;
    CancelVoteWarning();
    CancelPhase2Transition();
    CancelScheduledMapJump();
}

void ClearCache() {
    StringMapSnapshot snap = g_smGroupMaps.Snapshot();
    for (int i = 0; i < snap.Length; i++) {
        char k[64];
        snap.GetKey(i, k, sizeof(k));
        ArrayList al;
        g_smGroupMaps.GetValue(k, al);
        delete al;
    }
    delete snap;

    g_smGroupMaps.Clear();
    g_alGroupNames.Clear();
    g_smMapToGroup.Clear();
    g_smMapDisplay.Clear();
    g_smMapWorkshopId.Clear();
    g_smMapWorkshopMap.Clear();
    g_smGroupMinPlayers.Clear();
    g_smGroupMaxPlayers.Clear();
    g_smGroupExec.Clear();
    g_smMapExec.Clear();
    g_smPlayerNoms.Clear();
}

bool IsNumericString(const char[] text) {
    if (text[0] == '\0') {
        return false;
    }

    for (int i = 0; text[i] != '\0'; i++) {
        if (text[i] < '0' || text[i] > '9') {
            return false;
        }
    }
    return true;
}

void GetMapEntryDisplayName(const char[] mapEntry, char[] display, int maxlen) {
    if (!g_smMapDisplay.GetString(mapEntry, display, maxlen)) {
        strcopy(display, maxlen, mapEntry);
    }
}

// Copy of a group's maps in menu order, or null when the group has none.
// The caller must delete it.
ArrayList GetGroupMenuMaps(const char[] group) {
    ArrayList maps;
    if (!g_smGroupMaps.GetValue(group, maps) || maps == null || maps.Length == 0) {
        return null;
    }

    ArrayList sorted = maps.Clone();
    if (g_cvSortMaps.BoolValue) {
        sorted.SortCustom(SortByDisplayName);
    }
    return sorted;
}

public int SortByDisplayName(int index1, int index2, Handle array, Handle hndl) {
    ArrayList maps = view_as<ArrayList>(array);
    char map1[64], map2[64], display1[64], display2[64];
    maps.GetString(index1, map1, sizeof(map1));
    maps.GetString(index2, map2, sizeof(map2));
    GetMapEntryDisplayName(map1, display1, sizeof(display1));
    GetMapEntryDisplayName(map2, display2, sizeof(display2));
    return strcmp(display1, display2, false);
}

bool GetWorkshopInfoForEntry(const char[] mapEntry, char[] workshopId, int workshopIdLen, char[] workshopMap, int workshopMapLen) {
    workshopMap[0] = '\0';
    if (!g_smMapWorkshopId.GetString(mapEntry, workshopId, workshopIdLen)) {
        return false;
    }

    g_smMapWorkshopMap.GetString(mapEntry, workshopMap, workshopMapLen);
    return true;
}

bool IsMapEntryInHistory(const char[] mapEntry) {
    if (IsInHistory(mapEntry)) {
        return true;
    }

    char workshopMap[64];
    if (g_smMapWorkshopMap.GetString(mapEntry, workshopMap, sizeof(workshopMap)) && workshopMap[0] != '\0') {
        if (IsInHistory(workshopMap)) {
            return true;
        }
    }

    return false;
}

void ClearNextMapSelection() {
    g_sNextMap[0] = '\0';
    g_sNextMapTarget[0] = '\0';
    g_sNextWorkshopId[0] = '\0';
    g_bNextMapIsWorkshop = false;
}

// Forgets the decided next map and gives the engine its previous one back.
void DropNextMap() {
    g_bChangeOnRoundEnd = false;
    ClearNextMapSelection();
    RestorePreviousNextMap();
}

void SetNextMapSelection(const char[] mapEntry) {
    char display[64], workshopId[32], workshopMap[64];
    GetMapEntryDisplayName(mapEntry, display, sizeof(display));
    strcopy(g_sNextMap, sizeof(g_sNextMap), display);

    g_bNextMapIsWorkshop = GetWorkshopInfoForEntry(mapEntry, workshopId, sizeof(workshopId), workshopMap, sizeof(workshopMap));
    if (g_bNextMapIsWorkshop) {
        strcopy(g_sNextWorkshopId, sizeof(g_sNextWorkshopId), workshopId);
        if (workshopMap[0] != '\0') {
            strcopy(g_sNextMapTarget, sizeof(g_sNextMapTarget), workshopMap);
        } else {
            g_sNextMapTarget[0] = '\0';
        }
        return;
    }

    g_sNextWorkshopId[0] = '\0';
    strcopy(g_sNextMapTarget, sizeof(g_sNextMapTarget), mapEntry);
}

bool TryChangeToWorkshopMap(const char[] workshopId, const char[] fallbackMap) {
    if (workshopId[0] == '\0') {
        return false;
    }

    // host_workshop_map is the command that takes a published file id.
    // ds_workshop_changelevel expects a map NAME from the hosted collection,
    // so it is only usable when the entry declares one.
    if (CommandExists("host_workshop_map")) {
        ServerCommand("host_workshop_map %s", workshopId);
        ServerExecute();
        DebugLog("Workshop change using host_workshop_map %s.", workshopId);
        return true;
    }

    if (CommandExists("workshop_changelevel")) {
        ServerCommand("workshop_changelevel %s", workshopId);
        ServerExecute();
        DebugLog("Workshop change using workshop_changelevel %s.", workshopId);
        return true;
    }

    if (fallbackMap[0] != '\0' && CommandExists("ds_workshop_changelevel")) {
        ServerCommand("ds_workshop_changelevel %s", fallbackMap);
        ServerExecute();
        DebugLog("Workshop change using ds_workshop_changelevel %s.", fallbackMap);
        return true;
    }

    if (fallbackMap[0] != '\0') {
        DebugLog("Workshop command unavailable; using fallback map '%s'.", fallbackMap);
        ForceChangeLevel(fallbackMap, "UMI Workshop Fallback");
        return true;
    }

    LogError("UMI: No workshop change command found for workshop id '%s'.", workshopId);
    return false;
}

void ParseCycle() {
    KeyValues kv = new KeyValues("umi_mapcycle");
    char p[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, p, sizeof(p), "configs/umi_mapcycle.txt");
    if (!kv.ImportFromFile(p)) {
        LogError("UMI: Could not load mapcycle file: %s", p);
        delete kv;
        return;
    }

    int loadedGroups = 0;
    int loadedMaps = 0;
    if (kv.GotoFirstSubKey()) {
        do {
            char g[64];
            kv.GetSectionName(g, sizeof(g));

            // Optional player range for the whole group. Map entries are
            // sections, so these plain keys never collide with them.
            int minPlayers = kv.GetNum("min_players", 0);
            int maxPlayers = kv.GetNum("max_players", 0);
            char groupExec[PLATFORM_MAX_PATH];
            kv.GetString("exec", groupExec, sizeof(groupExec), "");

            ArrayList al = new ArrayList(ByteCountToCells(64));
            int invalidCount = 0;
            if (kv.GotoFirstSubKey()) {
                do {
                    char m[64];
                    kv.GetSectionName(m, sizeof(m));

                    char display[64], workshopId[32], workshopMap[64];
                    kv.GetString("display", display, sizeof(display), m);
                    kv.GetString("workshop_id", workshopId, sizeof(workshopId), "");
                    kv.GetString("map", workshopMap, sizeof(workshopMap), "");

                    if (workshopId[0] == '\0' && IsNumericString(m)) {
                        strcopy(workshopId, sizeof(workshopId), m);
                    }

                    bool isWorkshop = (workshopId[0] != '\0');
                    if (isWorkshop && !IsNumericString(workshopId)) {
                        invalidCount++;
                        LogError("UMI: Invalid workshop id '%s' in group '%s' (entry '%s' ignored).", workshopId, g, m);
                        continue;
                    }

                    if (!isWorkshop) {
                        bool valid = IsMapValid(m);
                        if (g_cvStrictMapValidation.BoolValue && !valid) {
                            invalidCount++;
                            LogError("UMI: Invalid map '%s' in group '%s' (ignored).", m, g);
                            continue;
                        }
                        if (!valid) {
                            DebugLog("Map '%s' in group '%s' is not validated by IsMapValid, but is allowed in soft mode.", m, g);
                        }
                    } else {
                        if (workshopMap[0] != '\0' && !IsMapValid(workshopMap)) {
                            DebugLog("Workshop entry '%s' (%s) has map fallback '%s' not validated yet.", m, workshopId, workshopMap);
                        }
                    }

                    al.PushString(m);
                    g_smMapToGroup.SetString(m, g);

                    char mapExec[PLATFORM_MAX_PATH];
                    kv.GetString("exec", mapExec, sizeof(mapExec), "");
                    if (mapExec[0] != '\0') {
                        char execKey[130];
                        Format(execKey, sizeof(execKey), "%s/%s", g, m);
                        g_smMapExec.SetString(execKey, mapExec);
                    }
                    if (!StrEqual(display, m, false)) {
                        g_smMapDisplay.SetString(m, display);
                    }
                    if (isWorkshop) {
                        g_smMapWorkshopId.SetString(m, workshopId);
                        if (workshopMap[0] != '\0') {
                            g_smMapWorkshopMap.SetString(m, workshopMap);
                        }
                    }
                    loadedMaps++;
                } while (kv.GotoNextKey());
                kv.GoBack();
            }

            if (al.Length > 0) {
                if (groupExec[0] != '\0') {
                    g_smGroupExec.SetString(g, groupExec);
                }

                ArrayList existing;
                if (g_smGroupMaps.GetValue(g, existing) && existing != null) {
                    // Duplicate section name: merge into the existing list, since
                    // overwriting it here would leak the previous handle.
                    for (int i = 0; i < al.Length; i++) {
                        char dupMap[64];
                        al.GetString(i, dupMap, sizeof(dupMap));
                        if (existing.FindString(dupMap) == -1) {
                            existing.PushString(dupMap);
                        }
                    }
                    delete al;
                    DebugLog("Merged duplicate group '%s' (%d maps total).", g, existing.Length);
                } else {
                    g_alGroupNames.PushString(g);
                    g_smGroupMaps.SetValue(g, al);
                    if (minPlayers > 0) {
                        g_smGroupMinPlayers.SetValue(g, minPlayers);
                    }
                    if (maxPlayers > 0) {
                        g_smGroupMaxPlayers.SetValue(g, maxPlayers);
                    }
                    loadedGroups++;
                    DebugLog("Loaded group '%s' with %d maps.", g, al.Length);
                }
            } else {
                LogError("UMI: Group '%s' has no valid maps and was excluded (invalid: %d).", g, invalidCount);
                delete al;
            }
        } while (kv.GotoNextKey());
    }

    DebugLog("ParseCycle complete: %d groups, %d maps.", loadedGroups, loadedMaps);
    delete kv;
}

// Runs the cfg files set with "exec" for the current map: the category's first,
// then the map's own, so the map can override it.
void ExecuteMapConfigs() {
    char currentMap[PLATFORM_MAX_PATH], name[64], workshopId[32];
    GetCurrentMap(currentMap, sizeof(currentMap));
    if (!GetMapDisplayName(currentMap, name, sizeof(name)) || name[0] == '\0') {
        strcopy(name, sizeof(name), currentMap);
    }
    ExtractWorkshopId(currentMap, workshopId, sizeof(workshopId));

    // A map can be in several categories: the one that won the vote decides,
    // otherwise the first one that lists it.
    char group[64], entry[64];
    for (int g = 0; g < g_alGroupNames.Length; g++) {
        char candidate[64];
        g_alGroupNames.GetString(g, candidate, sizeof(candidate));
        bool voted = StrEqual(candidate, g_sNextGroup);
        if (group[0] != '\0' && !voted) {
            continue;
        }

        ArrayList maps;
        if (!g_smGroupMaps.GetValue(candidate, maps) || maps == null) {
            continue;
        }

        for (int i = 0; i < maps.Length; i++) {
            char map[64], entryId[32], entryMap[64];
            maps.GetString(i, map, sizeof(map));
            bool workshop = GetWorkshopInfoForEntry(map, entryId, sizeof(entryId), entryMap, sizeof(entryMap));
            if (StrEqual(map, name, false) || (workshop && (StrEqual(entryId, workshopId) || StrEqual(entryMap, name, false)))) {
                strcopy(group, sizeof(group), candidate);
                strcopy(entry, sizeof(entry), map);
                break;
            }
        }
    }
    g_sNextGroup[0] = '\0';

    if (group[0] == '\0') {
        return;
    }

    char cfg[PLATFORM_MAX_PATH], execKey[130];
    if (g_smGroupExec.GetString(group, cfg, sizeof(cfg))) {
        ExecuteConfig(cfg);
    }
    Format(execKey, sizeof(execKey), "%s/%s", group, entry);
    if (g_smMapExec.GetString(execKey, cfg, sizeof(cfg))) {
        ExecuteConfig(cfg);
    }
}

void ExecuteConfig(const char[] file) {
    char cfg[PLATFORM_MAX_PATH], path[PLATFORM_MAX_PATH];
    strcopy(cfg, sizeof(cfg), file);
    if (StrContains(cfg, ".cfg", false) == -1) {
        StrCat(cfg, sizeof(cfg), ".cfg");
    }

    Format(path, sizeof(path), "cfg/%s", cfg);
    if (StrContains(cfg, "\"") != -1 || !FileExists(path)) {
        LogError("UMI: Config '%s' set in umi_mapcycle.txt was not found.", path);
        return;
    }

    DebugLog("Executing config '%s'.", cfg);
    ServerCommand("exec \"%s\"", cfg);
}

// Returns 0 when the group fits the current player count, otherwise the
// limit it breaks: a positive minimum or a negative maximum.
int GetGroupPlayerLimitBroken(const char[] group) {
    int players = GetRealCount();
    int limit;
    if (g_smGroupMinPlayers.GetValue(group, limit) && players < limit) {
        return limit;
    }
    if (g_smGroupMaxPlayers.GetValue(group, limit) && players > limit) {
        return -limit;
    }
    return 0;
}

// Groups allowed for the current player count. When none fits, every group
// is returned so a vote can still happen.
ArrayList GetAvailableGroups() {
    ArrayList groups = new ArrayList(ByteCountToCells(64));
    for (int i = 0; i < g_alGroupNames.Length; i++) {
        char g[64];
        g_alGroupNames.GetString(i, g, sizeof(g));
        if (GetGroupPlayerLimitBroken(g) == 0) {
            groups.PushString(g);
        }
    }

    if (groups.Length == 0) {
        DebugLog("No group fits %d players; offering every group.", GetRealCount());
        delete groups;
        groups = g_alGroupNames.Clone();
    }
    return groups;
}

bool HasHumanPlayers() {
    for (int i = 1; i <= MaxClients; i++) {
        if (IsValidHumanClient(i)) {
            return true;
        }
    }
    return false;
}

bool HasPlayersInTeams() {
    for (int i = 1; i <= MaxClients; i++) {
        if (IsValidHumanClient(i) && GetClientTeam(i) > 1) {
            return true;
        }
    }
    return false;
}

bool IsValidHumanClient(int client) {
    return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client);
}

public void OnClientPutInServer(int client) {
    if (client <= 0 || client > MaxClients) {
        return;
    }

    g_bPlayerRTVd[client] = false;
    g_sAdminSelectedMap[client][0] = '\0';
}

public void OnClientDisconnect(int client) {
    if (client <= 0 || client > MaxClients) {
        return;
    }

    if (g_bPlayerRTVd[client]) {
        g_bPlayerRTVd[client] = false;
        if (g_iVotesRTV > 0) {
            g_iVotesRTV--;
        }
        DebugLog("Client %d disconnected; RTV progress adjusted to %d.", client, g_iVotesRTV);
    }

    if (IsClientConnected(client) && !IsFakeClient(client)) {
        char steam[32];
        if (GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), false)) {
            g_smPlayerNoms.Remove(steam);
        }
    }

    g_sAdminSelectedMap[client][0] = '\0';
}

public void OnClientDisconnect_Post(int client) {
    // Re-checked here rather than in OnClientDisconnect: at that point the
    // leaver still counts as in-game, so GetRealCount() would be off by one.
    if (g_bVoteActive || g_iVotesRTV <= 0) {
        return;
    }

    CheckRTVThreshold();
}

void ResetRTVState() {
    g_iVotesRTV = 0;
    for (int i = 1; i <= MaxClients; i++) {
        g_bPlayerRTVd[i] = false;
    }
}

// During the countdown a vote on screen belongs to another plugin.
void CancelVoteMenu() {
    if (g_hWarningTimer == null && IsVoteInProgress()) {
        CancelVote();
    }
}

void CancelVoteWarning() {
    if (g_hWarningTimer != null) {
        delete g_hWarningTimer;
        g_hWarningTimer = null;
    }
}

void CancelPhase2Transition() {
    if (g_hPhase2Timer != null) {
        delete g_hPhase2Timer;
        g_hPhase2Timer = null;
    }
}

void CancelScheduledMapJump() {
    if (g_hMapJumpTimer != null) {
        delete g_hMapJumpTimer;
        g_hMapJumpTimer = null;
    }
    g_bMapChangeScheduled = false;
}

void ResetVoteFlowState() {
    g_bVoteActive = false;
    g_bChangeOnRoundEnd = false;
    g_bPhase1TieBreakActive = false;
    g_bPhase2TieBreakActive = false;
    g_iPhase1TieBreakRounds = 0;
    g_iPhase2TieBreakRounds = 0;
    strcopy(g_sWinningGroup, sizeof(g_sWinningGroup), "");
    CancelVoteWarning();
    CancelPhase2Transition();
    ResetRTVState();
}

void ResolvePhase1Winner(const char[] win) {
    g_bPhase1TieBreakActive = false;
    g_iPhase1TieBreakRounds = 0;

    if (StrEqual(win, "@ext")) {
        ExtendCurrentMap();
        g_fRTVCooldownStart = GetGameTime();
        g_iExtendCount++;
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                CPrintToChat(i, "%s%T", CHAT_PREFIX, "Vote_Extended", i, g_cvExtTime.IntValue);
            }
        }
        ResetVoteFlowState();
        return;
    }

    strcopy(g_sWinningGroup, sizeof(g_sWinningGroup), win);
    CancelPhase2Transition();
    g_hPhase2Timer = CreateTimer(1.0, Timer_Phase2);
}

void ResolvePhase2Winner(const char[] win) {
    g_bPhase2TieBreakActive = false;
    g_iPhase2TieBreakRounds = 0;
    ProcessPhase2Win(win);
}

void StartTieBreakPhase1(Menu sourceMenu, const int[] itemIndexes, int count) {
    Menu tieMenu = new Menu(H_Phase1, view_as<MenuAction>(MENU_ACTIONS_DEFAULT|MenuAction_Display|MenuAction_DisplayItem|MenuAction_VoteCancel));
    tieMenu.VoteResultCallback = VCB_Phase1;

    char title[128];
    Format(title, sizeof(title), "%T", "Menu_Title_Tiebreak_Phase1", LANG_SERVER);
    tieMenu.SetTitle("%s", title);

    // Every tied option goes to the runoff, not just the first two.
    char displayA[128], displayB[128];
    for (int i = 0; i < count; i++) {
        char info[64], display[128];
        sourceMenu.GetItem(itemIndexes[i], info, sizeof(info), _, display, sizeof(display));
        tieMenu.AddItem(info, display);

        if (i == 0) {
            strcopy(displayA, sizeof(displayA), display);
        } else if (i == 1) {
            strcopy(displayB, sizeof(displayB), display);
        }
    }
    tieMenu.ExitButton = false;

    g_bPhase1TieBreakActive = true;
    AnnounceTieBreak(count, displayA, displayB);
    DebugLog("Phase1 tie-break started between %d options (round %d).", count, g_iPhase1TieBreakRounds);
    PlayTieBreakSound();
    if (!tieMenu.DisplayVoteToAll(g_cvTieBreakTime.IntValue)) {
        LogError("UMI: Failed to display phase 1 tie-break vote.");
        g_bPhase1TieBreakActive = false;

        char fallback[64], fallbackDisplay[128];
        sourceMenu.GetItem(itemIndexes[GetRandomInt(0, count - 1)], fallback, sizeof(fallback), _, fallbackDisplay, sizeof(fallbackDisplay));
        AnnounceRandomTieFallback(fallbackDisplay);
        DebugLog("Phase1 tie-break display failed. Random fallback winner: '%s'.", fallback);
        ResolvePhase1Winner(fallback);
        delete tieMenu;
    }
}

void StartTieBreakPhase2(Menu sourceMenu, const int[] itemIndexes, int count) {
    Menu tieMenu = new Menu(H_Phase2, view_as<MenuAction>(MENU_ACTIONS_DEFAULT|MenuAction_Display|MenuAction_VoteCancel));
    tieMenu.VoteResultCallback = VCB_Phase2;

    char title[160];
    Format(title, sizeof(title), "%T", "Menu_Title_Tiebreak_Phase2", LANG_SERVER, g_sWinningGroup);
    tieMenu.SetTitle("%s", title);

    // Every tied option goes to the runoff, not just the first two.
    char displayA[128], displayB[128];
    for (int i = 0; i < count; i++) {
        char info[64], display[128];
        sourceMenu.GetItem(itemIndexes[i], info, sizeof(info), _, display, sizeof(display));
        tieMenu.AddItem(info, display);

        if (i == 0) {
            strcopy(displayA, sizeof(displayA), display);
        } else if (i == 1) {
            strcopy(displayB, sizeof(displayB), display);
        }
    }
    tieMenu.ExitButton = false;

    g_bPhase2TieBreakActive = true;
    AnnounceTieBreak(count, displayA, displayB);
    DebugLog("Phase2 tie-break started in group '%s' between %d options (round %d).", g_sWinningGroup, count, g_iPhase2TieBreakRounds);
    PlayTieBreakSound();
    if (!tieMenu.DisplayVoteToAll(g_cvTieBreakTime.IntValue)) {
        LogError("UMI: Failed to display phase 2 tie-break vote.");
        g_bPhase2TieBreakActive = false;

        char fallback[64], fallbackDisplay[128];
        sourceMenu.GetItem(itemIndexes[GetRandomInt(0, count - 1)], fallback, sizeof(fallback), _, fallbackDisplay, sizeof(fallbackDisplay));
        AnnounceRandomTieFallback(fallbackDisplay);
        DebugLog("Phase2 tie-break display failed. Random fallback winner: '%s'.", fallback);
        ResolvePhase2Winner(fallback);
        delete tieMenu;
    }
}

public void VCB_Phase1(Menu menu, int num_votes, int num_clients, const int[][] client_info, int num_items, const int[][] item_info) {
    if (num_items <= 0) {
        return;
    }

    int topVotes = item_info[0][VOTEINFO_ITEM_VOTES];
    int tiedCount = 0;
    while (tiedCount < num_items && item_info[tiedCount][VOTEINFO_ITEM_VOTES] == topVotes) {
        tiedCount++;
    }

    if (tiedCount >= 2) {
        if (g_cvTieBreakEnable.BoolValue && g_iPhase1TieBreakRounds < g_cvTieBreakMaxRounds.IntValue) {
            g_iPhase1TieBreakRounds++;

            int tied[MAX_TIEBREAK_OPTIONS];
            int used = 0;
            for (int i = 0; i < tiedCount && used < MAX_TIEBREAK_OPTIONS; i++) {
                tied[used++] = item_info[i][VOTEINFO_ITEM_INDEX];
            }
            if (used < tiedCount) {
                DebugLog("Phase1 tie-break truncated from %d to %d options.", tiedCount, used);
            }

            StartTieBreakPhase1(menu, tied, used);
            return;
        }

        int pick = GetRandomInt(0, tiedCount - 1);
        int winIndex = item_info[pick][VOTEINFO_ITEM_INDEX];
        char win[64], winDisplay[128];
        menu.GetItem(winIndex, win, sizeof(win), _, winDisplay, sizeof(winDisplay));
        AnnounceRandomTieFallback(winDisplay);
        DebugLog("Phase1 tie fallback picked '%s' (tied=%d, rounds=%d, enabled=%d).", win, tiedCount, g_iPhase1TieBreakRounds, g_cvTieBreakEnable.IntValue);
        ResolvePhase1Winner(win);
        return;
    }

    char winner[64];
    menu.GetItem(item_info[0][VOTEINFO_ITEM_INDEX], winner, sizeof(winner));
    DebugLog("Phase1 winner resolved: '%s' (votes=%d/%d).", winner, topVotes, num_votes);
    ResolvePhase1Winner(winner);
}

public void VCB_Phase2(Menu menu, int num_votes, int num_clients, const int[][] client_info, int num_items, const int[][] item_info) {
    if (num_items <= 0) {
        return;
    }

    int topVotes = item_info[0][VOTEINFO_ITEM_VOTES];
    int tiedCount = 0;
    while (tiedCount < num_items && item_info[tiedCount][VOTEINFO_ITEM_VOTES] == topVotes) {
        tiedCount++;
    }

    if (tiedCount >= 2) {
        if (g_cvTieBreakEnable.BoolValue && g_iPhase2TieBreakRounds < g_cvTieBreakMaxRounds.IntValue) {
            g_iPhase2TieBreakRounds++;

            int tied[MAX_TIEBREAK_OPTIONS];
            int used = 0;
            for (int i = 0; i < tiedCount && used < MAX_TIEBREAK_OPTIONS; i++) {
                tied[used++] = item_info[i][VOTEINFO_ITEM_INDEX];
            }
            if (used < tiedCount) {
                DebugLog("Phase2 tie-break truncated from %d to %d options.", tiedCount, used);
            }

            StartTieBreakPhase2(menu, tied, used);
            return;
        }

        int pick = GetRandomInt(0, tiedCount - 1);
        int winIndex = item_info[pick][VOTEINFO_ITEM_INDEX];
        char win[64];
        char winDisplay[64];
        menu.GetItem(winIndex, win, sizeof(win));
        GetMapEntryDisplayName(win, winDisplay, sizeof(winDisplay));
        AnnounceRandomTieFallback(winDisplay);
        DebugLog("Phase2 tie fallback picked '%s' (group='%s', tied=%d, rounds=%d, enabled=%d).", winDisplay, g_sWinningGroup, tiedCount, g_iPhase2TieBreakRounds, g_cvTieBreakEnable.IntValue);
        ResolvePhase2Winner(win);
        return;
    }

    char winner[64];
    menu.GetItem(item_info[0][VOTEINFO_ITEM_INDEX], winner, sizeof(winner));
    DebugLog("Phase2 winner resolved: '%s' (votes=%d/%d).", winner, topVotes, num_votes);
    ResolvePhase2Winner(winner);
}

void ScheduleMapJump(float delay) {
    if (g_bMapChangeScheduled || StrEqual(g_sNextMap, "")) {
        DebugLog("ScheduleMapJump ignored (scheduled=%d, nextmap='%s').", g_bMapChangeScheduled, g_sNextMap);
        return;
    }

    if (delay < MIN_MAP_CHANGE_DELAY) {
        delay = MIN_MAP_CHANGE_DELAY;
    }

    int seconds = RoundToCeil(delay);
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "Map_Changing_In", i, g_sNextMap, seconds);
        }
    }

    g_bMapChangeScheduled = true;
    DebugLog("Scheduling map jump to '%s' in %.1f seconds.", g_sNextMap, delay);
    g_hMapJumpTimer = CreateTimer(delay, Timer_Jump, _, TIMER_FLAG_NO_MAPCHANGE);
}

// --- FASE 1: CATEGORIA ---
// Runs the countdown, when there is one, and then phase 1.
bool StartVote(int trigger) {
    int seconds = g_cvVoteWarning.IntValue;
    if (seconds <= 0 || g_alGroupNames.Length == 0) {
        return StartPhase1(trigger);
    }

    // Another plugin's vote is not a problem here: the countdown waits for it.
    if (g_bVoteActive) {
        return false;
    }

    g_bVoteActive = true;
    g_iTriggerType = trigger;
    g_iWarningLeft = seconds;

    if (IsWarningShownIn("chat")) {
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                CPrintToChat(i, "%s%T", CHAT_PREFIX, "Vote_Warning", i, seconds);
            }
        }
    }

    char sound[PLATFORM_MAX_PATH];
    if (g_smSetSounds.GetString("warning", sound, sizeof(sound))) {
        PlaySoundToPlayers(sound);
    }

    ShowVoteCountdown();
    g_hWarningTimer = CreateTimer(1.0, Timer_VoteWarning, _, TIMER_REPEAT);
    return true;
}

bool IsWarningShownIn(const char[] place) {
    char display[64];
    g_cvWarningDisplay.GetString(display, sizeof(display));
    return StrContains(display, place, false) != -1;
}

void ShowVoteCountdown() {
    bool hint = IsWarningShownIn("hint");
    bool hud = IsWarningShownIn("hud");
    bool center = IsWarningShownIn("center");
    if (hud && g_hHudSync == null) {
        hud = false;
        center = true;
    }

    for (int i = 1; i <= MaxClients; i++) {
        if (!IsClientInGame(i) || IsFakeClient(i)) {
            continue;
        }

        char text[128];
        Format(text, sizeof(text), "%T", "Vote_Countdown", i, g_iWarningLeft);
        if (center) {
            PrintCenterText(i, "%s", text);
        }
        if (hint) {
            PrintHintText(i, "%s", text);
        }
        if (hud) {
            // Upper middle, a bit longer than a second so it does not blink.
            SetHudTextParams(-1.0, 0.2, 1.2, 255, 200, 0, 255, 0, 0.0, 0.0, 0.1);
            ShowSyncHudText(i, g_hHudSync, "%s", text);
        }
    }

    char sound[PLATFORM_MAX_PATH];
    if (GetCountdownSound(g_iWarningLeft, sound, sizeof(sound))) {
        PlaySoundToPlayers(sound);
    }
}

public Action Timer_VoteWarning(Handle timer) {
    // Everybody left: same rule as the time-based vote on an empty server.
    if (g_iTriggerType != 3 && g_cvEmptySkipVote.BoolValue && !HasHumanPlayers()) {
        g_hWarningTimer = null;
        ResetVoteFlowState();
        g_bAutoVoteFired = false;
        return Plugin_Stop;
    }

    if (g_iWarningLeft > 0) {
        g_iWarningLeft--;
    }
    if (g_iWarningLeft > 0) {
        ShowVoteCountdown();
        return Plugin_Continue;
    }

    // Another plugin's vote is on screen: wait for it instead of failing.
    if (IsVoteInProgress()) {
        return Plugin_Continue;
    }

    g_hWarningTimer = null;
    g_bVoteActive = false;
    if (!StartPhase1(g_iTriggerType)) {
        ResetVoteFlowState();
        g_bAutoVoteFired = false;
    }
    return Plugin_Stop;
}

bool StartPhase1(int trigger) {
    if (g_bVoteActive || IsVoteInProgress()) {
        return false;
    }

    if (g_alGroupNames.Length == 0) {
        LogError("UMI: StartPhase1 aborted because no map groups were loaded.");
        return false;
    }

    g_bVoteActive = true;
    g_bPhase1TieBreakActive = false;
    g_bPhase2TieBreakActive = false;
    g_iPhase1TieBreakRounds = 0;
    g_iPhase2TieBreakRounds = 0;
    g_iTriggerType = trigger;
    PlayVoteSound(1);

    Menu menu = new Menu(H_Phase1, view_as<MenuAction>(MENU_ACTIONS_DEFAULT|MenuAction_Display|MenuAction_DisplayItem|MenuAction_VoteCancel));
    menu.VoteResultCallback = VCB_Phase1;
    char title[128];
    Format(title, sizeof(title), "%T", "Menu_Title_Phase1", LANG_SERVER);
    menu.SetTitle("%s", title);

    if (g_iExtendCount < g_cvMaxExt.IntValue) {
        char extText[64];
        Format(extText, sizeof(extText), "%T", "Extend_Map", LANG_SERVER);
        menu.AddItem("@ext", extText);
    }

    ArrayList groups = GetAvailableGroups();
    for (int i = 0; i < groups.Length; i++) {
        char n[64];
        groups.GetString(i, n, sizeof(n));
        menu.AddItem(n, n);
    }
    delete groups;

    menu.ExitButton = false;
    if (!menu.DisplayVoteToAll(g_cvVoteDuration.IntValue)) {
        LogError("UMI: Failed to display phase 1 vote.");
        ResetVoteFlowState();
        delete menu;
        return false;
    }
    return true;
}

public int H_Phase1(Menu menu, MenuAction action, int p1, int p2) {
    if (action == MenuAction_Display) {
        // The panel is shared by every voter, so the title has to be translated
        // per client here instead of once with LANG_SERVER.
        char title[128];
        Format(title, sizeof(title), "%T", g_bPhase1TieBreakActive ? "Menu_Title_Tiebreak_Phase1" : "Menu_Title_Phase1", p1);
        Panel panel = view_as<Panel>(p2);
        panel.SetTitle(title);
    } else if (action == MenuAction_DisplayItem) {
        char info[64];
        menu.GetItem(p2, info, sizeof(info));
        if (StrEqual(info, "@ext")) {
            char extText[64];
            Format(extText, sizeof(extText), "%T", "Extend_Map", p1);
            return RedrawMenuItem(extText);
        }
    } else if (action == MenuAction_VoteCancel) {
        if (p1 != VoteCancel_NoVotes) {
            // Any other cancellation must clear the tie-break flag, otherwise
            // MenuAction_End below leaves g_bVoteActive stuck on.
            g_bPhase1TieBreakActive = false;
            // Without this, a vote canceled from outside UMI would keep the
            // RTV votes and nobody could use !rtv again on this map.
            ResetRTVState();
            g_fRTVCooldownStart = GetGameTime();
            return 0;
        }

        char win[64];
        if (g_bPhase1TieBreakActive && menu.ItemCount > 0) {
            int randomItem = GetRandomInt(0, menu.ItemCount - 1);
            menu.GetItem(randomItem, win, sizeof(win));
            ResolvePhase1Winner(win);
        } else if (g_alGroupNames.Length > 0) {
            ArrayList groups = GetAvailableGroups();
            groups.GetString(GetRandomInt(0, groups.Length - 1), win, sizeof(win));
            delete groups;
            strcopy(g_sWinningGroup, sizeof(g_sWinningGroup), win);
            for (int i = 1; i <= MaxClients; i++) {
                if (IsClientInGame(i) && !IsFakeClient(i)) {
                    CPrintToChat(i, "%s%T", CHAT_PREFIX, "No_Votes_Category", i);
                }
            }
            CancelPhase2Transition();
            g_hPhase2Timer = CreateTimer(1.0, Timer_Phase2);
        } else {
            g_bVoteActive = false;
        }
    } else if (action == MenuAction_End) {
        if (StrEqual(g_sWinningGroup, "") && !g_bPhase1TieBreakActive) {
            g_bVoteActive = false;
        }
        delete menu;
    }
    return 0;
}

// --- FASE 2: MAPA ---
public Action Timer_Phase2(Handle timer) {
    if (timer == g_hPhase2Timer) {
        g_hPhase2Timer = null;
    }

    if (!g_bVoteActive || StrEqual(g_sWinningGroup, "")) {
        return Plugin_Stop;
    }

    // Another plugin's vote is on screen: wait for it instead of failing.
    if (IsVoteInProgress()) {
        DebugLog("Phase2 delayed because another vote is in progress.");
        g_hPhase2Timer = CreateTimer(1.0, Timer_Phase2);
        return Plugin_Stop;
    }

    Menu menu = new Menu(H_Phase2, view_as<MenuAction>(MENU_ACTIONS_DEFAULT|MenuAction_Display|MenuAction_VoteCancel));
    menu.VoteResultCallback = VCB_Phase2;
    char title[128];
    Format(title, sizeof(title), "%T", "Menu_Title_Phase2", LANG_SERVER, g_sWinningGroup);
    menu.SetTitle("%s", title);

    g_alCurrentVoteOptions.Clear();
    ArrayList alP;
    g_smGroupMaps.GetValue(g_sWinningGroup, alP);

    if (alP != null) {
        ArrayList alT = alP.Clone();
        int add = 0;

        StringMapSnapshot snap = g_smPlayerNoms.Snapshot();
        for (int i = 0; i < snap.Length; i++) {
            char steam[32], nomMap[64];
            snap.GetKey(i, steam, sizeof(steam));
            g_smPlayerNoms.GetString(steam, nomMap, sizeof(nomMap));

            // Looked up in the list itself: a map can be in several categories.
            if (alP.FindString(nomMap) != -1) {
                if (!IsMapEntryInHistory(nomMap)) {
                    if (g_alCurrentVoteOptions.FindString(nomMap) == -1) {
                        char nomDisplay[64];
                        GetMapEntryDisplayName(nomMap, nomDisplay, sizeof(nomDisplay));
                        menu.AddItem(nomMap, nomDisplay);
                        g_alCurrentVoteOptions.PushString(nomMap);
                        add++;
                    }

                    int idx = alT.FindString(nomMap);
                    if (idx != -1) {
                        alT.Erase(idx);
                    }

                    if (add >= g_cvMaxMaps.IntValue) {
                        break;
                    }
                }
            }
        }
        delete snap;

        while (add < g_cvMaxMaps.IntValue && alT.Length > 0) {
            int r = GetRandomInt(0, alT.Length - 1);
            char m[64];
            alT.GetString(r, m, sizeof(m));
            if (!IsMapEntryInHistory(m)) {
                if (g_alCurrentVoteOptions.FindString(m) == -1) {
                    char mapDisplay[64];
                    GetMapEntryDisplayName(m, mapDisplay, sizeof(mapDisplay));
                    menu.AddItem(m, mapDisplay);
                    g_alCurrentVoteOptions.PushString(m);
                    add++;
                }
            }
            alT.Erase(r);
        }

        if (add == 0) {
            for (int i = 0; i < alP.Length && add < g_cvMaxMaps.IntValue; i++) {
                char fallbackMap[64];
                alP.GetString(i, fallbackMap, sizeof(fallbackMap));
                if (g_alCurrentVoteOptions.FindString(fallbackMap) == -1) {
                    char fallbackDisplay[64];
                    GetMapEntryDisplayName(fallbackMap, fallbackDisplay, sizeof(fallbackDisplay));
                    menu.AddItem(fallbackMap, fallbackDisplay);
                    g_alCurrentVoteOptions.PushString(fallbackMap);
                    add++;
                }
            }
        }
        delete alT;
    }

    if (g_alCurrentVoteOptions.Length == 0) {
        LogError("UMI: Phase 2 aborted because group '%s' has no valid map options.", g_sWinningGroup);
        ResetVoteFlowState();
        delete menu;
        return Plugin_Stop;
    }

    PlayVoteSound(1);
    menu.ExitButton = false;
    if (!menu.DisplayVoteToAll(g_cvVoteDuration.IntValue)) {
        LogError("UMI: Failed to display phase 2 vote for group '%s'.", g_sWinningGroup);
        ResetVoteFlowState();
        delete menu;
        return Plugin_Stop;
    }
    return Plugin_Handled;
}

public int H_Phase2(Menu menu, MenuAction action, int p1, int p2) {
    if (action == MenuAction_Display) {
        // The panel is shared by every voter, so the title has to be translated
        // per client here instead of once with LANG_SERVER.
        char title[160];
        Format(title, sizeof(title), "%T", g_bPhase2TieBreakActive ? "Menu_Title_Tiebreak_Phase2" : "Menu_Title_Phase2", p1, g_sWinningGroup);
        Panel panel = view_as<Panel>(p2);
        panel.SetTitle(title);
    } else if (action == MenuAction_VoteCancel) {
        if (p1 != VoteCancel_NoVotes) {
            // Any other cancellation must clear the tie-break flag, otherwise
            // MenuAction_End below leaves g_bVoteActive stuck on.
            g_bPhase2TieBreakActive = false;
            // Without this, a vote canceled from outside UMI would keep the
            // RTV votes and nobody could use !rtv again on this map.
            ResetRTVState();
            g_fRTVCooldownStart = GetGameTime();
            return 0;
        }

        char win[64];
        if (g_bPhase2TieBreakActive && menu.ItemCount > 0) {
            int randomItem = GetRandomInt(0, menu.ItemCount - 1);
            menu.GetItem(randomItem, win, sizeof(win));
        } else if (g_alCurrentVoteOptions.Length > 0) {
            g_alCurrentVoteOptions.GetString(GetRandomInt(0, g_alCurrentVoteOptions.Length - 1), win, sizeof(win));
        } else {
            GetCurrentMap(win, sizeof(win));
        }

        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                CPrintToChat(i, "%s%T", CHAT_PREFIX, "No_Votes_Map", i);
            }
        }
        ResolvePhase2Winner(win);
    } else if (action == MenuAction_End) {
        if (!g_bChangeOnRoundEnd && StrEqual(g_sNextMap, "") && !g_bPhase2TieBreakActive) {
            g_bVoteActive = false;
        }
        if (!g_bPhase2TieBreakActive) {
            strcopy(g_sWinningGroup, sizeof(g_sWinningGroup), "");
        }
        delete menu;
    }
    return 0;
}

void ProcessPhase2Win(const char[] win) {
    CapturePreviousNextMap();
    SetNextMapSelection(win);
    strcopy(g_sNextGroup, sizeof(g_sNextGroup), g_sWinningGroup);

    if (g_bNextMapIsWorkshop) {
        DebugLog("Phase2 winner is workshop entry '%s' (id=%s, fallback='%s').", g_sNextMap, g_sNextWorkshopId, g_sNextMapTarget);
        SyncWorkshopNextMap();
    } else if (!SetNextMap(g_sNextMapTarget)) {
        LogError("UMI: SetNextMap failed for voted map '%s'.", g_sNextMapTarget);
    }
    PlayVoteSound(2);

    CancelPhase2Transition();
    CancelScheduledMapJump();
    g_bVoteActive = false;
    ResetRTVState();

    int act = (g_iTriggerType == 1) ? g_cvActionRTV.IntValue : g_cvActionAuto.IntValue;
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, (act == 0 ? "Vote_Won_Instant" : "Vote_Won_RoundEnd"), i, g_sNextMap);
        }
    }

    if (act == 0) {
        ScheduleMapJump(3.0);
    } else {
        g_bChangeOnRoundEnd = true;
    }
}

void PushMapHistory(const char[] map) {
    if (map[0] == '\0') {
        return;
    }

    // A map played again counts from now, not from the first time.
    int known = g_alMapHistory.FindString(map);
    if (known != -1) {
        g_alMapHistory.Erase(known);
    }

    g_alMapHistory.PushString(map);
    while (g_alMapHistory.Length > g_cvHistory.IntValue) {
        g_alMapHistory.Erase(0);
    }
}

bool ExtractWorkshopId(const char[] mapPath, char[] id, int maxlen) {
    id[0] = '\0';

    if (strncmp(mapPath, "workshop", 8, false) != 0) {
        return false;
    }

    // TF2 style: workshop/cp_name.ugc123456789
    int ugc = StrContains(mapPath, ".ugc", false);
    if (ugc != -1) {
        strcopy(id, maxlen, mapPath[ugc + 4]);
        return IsNumericString(id);
    }

    // CS:GO style: workshop/123456789/de_name
    int start = 8;
    if (mapPath[start] != '/' && mapPath[start] != '\\') {
        return false;
    }
    start++;

    int len = 0;
    while (mapPath[start + len] != '\0' && mapPath[start + len] != '/' && mapPath[start + len] != '\\' && len < maxlen - 1) {
        id[len] = mapPath[start + len];
        len++;
    }
    id[len] = '\0';
    return IsNumericString(id);
}

void PushCurrentMapToHistory() {
    char currentMap[PLATFORM_MAX_PATH];
    GetCurrentMap(currentMap, sizeof(currentMap));

    // Workshop maps are reported as a path, never as the plain name a mapcycle
    // entry uses, so normalize before recording them.
    char display[64];
    if (!GetMapDisplayName(currentMap, display, sizeof(display)) || display[0] == '\0') {
        strcopy(display, sizeof(display), currentMap);
    }
    PushMapHistory(display);

    // Entries keyed by the raw workshop id would still never match the name.
    char workshopId[32], group[64];
    if (ExtractWorkshopId(currentMap, workshopId, sizeof(workshopId))
        && !StrEqual(workshopId, display, false)
        && g_smMapToGroup.GetString(workshopId, group, sizeof(group))) {
        PushMapHistory(workshopId);
    }
}

void SyncWorkshopNextMap() {
    // Keep the engine/nextmap value in sync when the real map name is known, so a
    // time limit reached before our own change does not fall back to a stale map.
    if (g_sNextMapTarget[0] == '\0' || !IsMapValid(g_sNextMapTarget)) {
        return;
    }

    if (!SetNextMap(g_sNextMapTarget)) {
        LogError("UMI: SetNextMap failed for workshop fallback '%s'.", g_sNextMapTarget);
    }
}

void AnnounceTieBreak(int tiedCount, const char[] displayA, const char[] displayB) {
    if (!g_cvTieBreakAnnounce.BoolValue) {
        return;
    }

    for (int i = 1; i <= MaxClients; i++) {
        if (!IsClientInGame(i) || IsFakeClient(i)) {
            continue;
        }

        if (tiedCount > 2) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "Vote_Tie_Detected_Multi", i, tiedCount);
        } else {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "Vote_Tie_Detected", i, displayA, displayB);
        }
    }
}

void AnnounceRandomTieFallback(const char[] display) {
    if (!g_cvTieBreakAnnounce.BoolValue) {
        return;
    }

    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "Vote_Tie_Fallback_Random", i, display);
        }
    }
}

bool IsInHistory(const char[] map) {
    for (int i = 0; i < g_alMapHistory.Length; i++) {
        char m[64];
        g_alMapHistory.GetString(i, m, sizeof(m));
        if (StrEqual(map, m, false)) {
            return true;
        }
    }
    return false;
}

// --- COMANDOS ---
int GetRTVRequired() {
    return RoundToCeil(GetRealCount() * g_cvRTVRatio.FloatValue);
}

// Seconds left before !rtv is allowed, 0 or less when it already is.
float GetRTVWait() {
    float now = GetGameTime();
    float wait = g_fMapStartTime + g_cvRTVDelay.FloatValue * 60.0 - now;

    // With a next map already decided, RTV only skips to it: no cooldown.
    if (g_fRTVCooldownStart >= 0.0 && StrEqual(g_sNextMap, "")) {
        float cooldown = g_fRTVCooldownStart + g_cvRTVCooldown.FloatValue * 60.0 - now;
        if (cooldown > wait) {
            wait = cooldown;
        }
    }
    return wait;
}

bool HasRTVMinPlayers() {
    return GetRealCount() >= g_cvRTVMinPlayers.IntValue;
}

void CheckRTVThreshold() {
    // Players leaving can lower the required count, but not below the minimum.
    if (g_iVotesRTV < GetRTVRequired() || !HasRTVMinPlayers()) {
        return;
    }

    if (!StrEqual(g_sNextMap, "")) {
        // Players voted to skip the wait, so this never waits for the round end.
        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                CPrintToChat(i, "%s%T", CHAT_PREFIX, "RTV_Skip_Won", i, g_sNextMap);
            }
        }
        ResetRTVState();
        ScheduleMapJump(3.0);
        return;
    }

    if (!StartVote(1)) {
        LogError("UMI: RTV threshold reached but the vote could not start.");
        ResetRTVState();
    }
}

public Action Cmd_RTV(int client, int args) {
    if (!IsValidHumanClient(client)) {
        return Plugin_Handled;
    }

    if (!g_cvRTVEnable.BoolValue) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Disabled", client);
        return Plugin_Handled;
    }

    if (g_bVoteActive) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Denied_VoteActive", client);
        return Plugin_Handled;
    }

    // The change is seconds away: do not start counting votes again.
    if (g_bMapChangeScheduled) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Skip_Won", client, g_sNextMap);
        return Plugin_Handled;
    }

    if (g_bPlayerRTVd[client]) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Already_Voted", client, g_iVotesRTV, GetRTVRequired());
        return Plugin_Handled;
    }

    if (!HasRTVMinPlayers()) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Min_Players", client, g_cvRTVMinPlayers.IntValue, GetRealCount());
        return Plugin_Handled;
    }

    float wait = GetRTVWait();
    if (wait > 0.0) {
        int diff = RoundToCeil(wait);
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Denied", client, diff / 60, diff % 60);
        return Plugin_Handled;
    }

    g_bPlayerRTVd[client] = true;
    g_iVotesRTV++;

    int req = GetRTVRequired();
    bool skipMode = !StrEqual(g_sNextMap, "");
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, (skipMode ? "RTV_Skip_Initiated" : "RTV_Initiated"), i, client, g_iVotesRTV, req);
        }
    }

    CheckRTVThreshold();
    return Plugin_Handled;
}

public Action Cmd_UnRTV(int client, int args) {
    if (!IsValidHumanClient(client)) {
        return Plugin_Handled;
    }

    if (!g_cvRTVEnable.BoolValue) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Disabled", client);
        return Plugin_Handled;
    }

    if (g_bVoteActive) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "RTV_Denied_VoteActive", client);
        return Plugin_Handled;
    }

    if (!g_bPlayerRTVd[client]) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "UnRTV_Not_Voted", client);
        return Plugin_Handled;
    }

    g_bPlayerRTVd[client] = false;
    if (g_iVotesRTV > 0) {
        g_iVotesRTV--;
    }

    int req = GetRTVRequired();
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "UnRTV_Done", i, client, g_iVotesRTV, req);
        }
    }
    return Plugin_Handled;
}

public Action Cmd_NomList(int client, int args) {
    if (!IsValidHumanClient(client)) {
        return Plugin_Handled;
    }

    if (!g_cvNominateEnable.BoolValue) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Disabled", client);
        return Plugin_Handled;
    }

    StringMapSnapshot snap = g_smPlayerNoms.Snapshot();
    if (snap.Length == 0) {
        delete snap;
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nomlist_Empty", client);
        return Plugin_Handled;
    }

    CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nomlist_Header", client, snap.Length);
    for (int i = 0; i < snap.Length; i++) {
        char steam[32], map[64], mapDisplay[64], grp[64], name[MAX_NAME_LENGTH];
        snap.GetKey(i, steam, sizeof(steam));
        g_smPlayerNoms.GetString(steam, map, sizeof(map));
        GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));
        g_smMapToGroup.GetString(map, grp, sizeof(grp));
        GetNominatorName(steam, name, sizeof(name));
        CPrintToChat(client, "%T", "Nomlist_Entry", client, mapDisplay, grp, name);
    }
    delete snap;
    return Plugin_Handled;
}

void GetNominatorName(const char[] steam, char[] name, int maxlen) {
    char auth[32];
    for (int i = 1; i <= MaxClients; i++) {
        if (IsValidHumanClient(i) && GetClientAuthId(i, AuthId_Steam2, auth, sizeof(auth), true) && StrEqual(auth, steam)) {
            GetClientName(i, name, maxlen);
            return;
        }
    }
    strcopy(name, maxlen, "?");
}

public Action Cmd_Nominate(int client, int args) {
    char query[64];
    GetCmdArgString(query, sizeof(query));
    StartNominate(client, query);
    return Plugin_Handled;
}

// Opens the category menu, or nominates by full or partial map name.
void StartNominate(int client, char query[64]) {
    if (!IsValidHumanClient(client)) {
        return;
    }

    if (!g_cvNominateEnable.BoolValue) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Disabled", client);
        return;
    }

    if (!StrEqual(g_sNextMap, "")) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Denied_Decided", client, g_sNextMap);
        return;
    }

    if (g_alGroupNames.Length == 0) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "No_Groups_Loaded", client);
        return;
    }

    StripQuotes(query);
    TrimString(query);
    if (query[0] != '\0') {
        NominateByName(client, query);
        return;
    }

    Menu m = new Menu(H_NomGroup);
    char title[128];
    Format(title, sizeof(title), "%T", "Menu_Title_Nominate_Mod", client);
    m.SetTitle("%s", title);
    ArrayList available = GetAvailableGroups();
    for (int i = 0; i < g_alGroupNames.Length; i++) {
        char n[64];
        g_alGroupNames.GetString(i, n, sizeof(n));
        if (available.FindString(n) != -1) {
            m.AddItem(n, n);
            continue;
        }

        // Shown greyed out with its limit, so players know why it is missing
        // from the vote.
        char limitText[64], d[128];
        FormatGroupLimit(client, n, limitText, sizeof(limitText));
        Format(d, sizeof(d), "%s (%s)", n, limitText);
        m.AddItem(n, d, ITEMDRAW_DISABLED);
    }
    delete available;
    m.Display(client, 20);
}

void NominateByName(int client, const char[] query) {
    ArrayList matches = FindMapsByName(query);
    if (matches.Length == 0) {
        delete matches;
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Not_Found", client);
        return;
    }

    ArrayList nominated = GetNominatedMaps();
    ArrayList available = GetAvailableGroups();
    char map[64], reason[64];

    if (matches.Length == 1) {
        matches.GetString(0, map, sizeof(map));
        if (IsNominationBlocked(client, map, nominated, available, reason, sizeof(reason))) {
            char mapDisplay[64];
            GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));
            CPrintToChat(client, "%s{green}%s {default}(%s)", CHAT_PREFIX, mapDisplay, reason);
        } else {
            NominateMap(client, map);
        }
    } else {
        Menu m = new Menu(H_NomMap);
        char title[128];
        Format(title, sizeof(title), "%T", "Menu_Title_Nominate_Map", client, query);
        m.SetTitle("%s", title);
        for (int i = 0; i < matches.Length; i++) {
            matches.GetString(i, map, sizeof(map));
            AddNominateItem(m, client, map, nominated, available);
        }
        m.Display(client, 20);
    }

    delete available;
    delete nominated;
    delete matches;
}

// Maps whose entry or displayed name contains the text. An exact name wins
// over partial matches, so "de_dust" does not also bring "de_dust2".
ArrayList FindMapsByName(const char[] query) {
    ArrayList matches = new ArrayList(ByteCountToCells(64));
    for (int g = 0; g < g_alGroupNames.Length; g++) {
        char group[64];
        g_alGroupNames.GetString(g, group, sizeof(group));
        ArrayList maps;
        if (!g_smGroupMaps.GetValue(group, maps) || maps == null) {
            continue;
        }

        for (int i = 0; i < maps.Length; i++) {
            char map[64], mapDisplay[64];
            maps.GetString(i, map, sizeof(map));
            GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));

            if (StrEqual(map, query, false) || StrEqual(mapDisplay, query, false)) {
                matches.Clear();
                matches.PushString(map);
                return matches;
            }
            // The same map can be listed in several categories.
            if ((StrContains(map, query, false) != -1 || StrContains(mapDisplay, query, false) != -1) && matches.FindString(map) == -1) {
                matches.PushString(map);
            }
        }
    }

    if (g_cvSortMaps.BoolValue) {
        matches.SortCustom(SortByDisplayName);
    }
    return matches;
}

ArrayList GetNominatedMaps() {
    ArrayList nominated = new ArrayList(ByteCountToCells(64));
    StringMapSnapshot snap = g_smPlayerNoms.Snapshot();
    for (int i = 0; i < snap.Length; i++) {
        char k[32], v[64];
        snap.GetKey(i, k, sizeof(k));
        g_smPlayerNoms.GetString(k, v, sizeof(v));
        if (v[0] != '\0' && nominated.FindString(v) == -1) {
            nominated.PushString(v);
        }
    }
    delete snap;
    return nominated;
}

bool IsNominationBlocked(int client, const char[] map, ArrayList nominated, ArrayList available, char[] reason, int maxlen) {
    if (IsMapEntryInHistory(map)) {
        Format(reason, maxlen, "%T", "Recently_Played", client);
        return true;
    }
    if (nominated.FindString(map) != -1) {
        Format(reason, maxlen, "%T", "Already_Nominated", client);
        return true;
    }

    if (!IsMapInGroups(map, available)) {
        char group[64];
        g_smMapToGroup.GetString(map, group, sizeof(group));
        FormatGroupLimit(client, group, reason, maxlen);
        return true;
    }
    return false;
}

bool IsMapInGroups(const char[] map, ArrayList groups) {
    for (int i = 0; i < groups.Length; i++) {
        char group[64];
        groups.GetString(i, group, sizeof(group));
        ArrayList maps;
        if (g_smGroupMaps.GetValue(group, maps) && maps != null && maps.FindString(map) != -1) {
            return true;
        }
    }
    return false;
}

void AddNominateItem(Menu menu, int client, const char[] map, ArrayList nominated, ArrayList available) {
    char mapDisplay[64], reason[64];
    GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));
    if (IsNominationBlocked(client, map, nominated, available, reason, sizeof(reason))) {
        char text[128];
        Format(text, sizeof(text), "%s (%s)", mapDisplay, reason);
        menu.AddItem(map, text, ITEMDRAW_DISABLED);
    } else {
        menu.AddItem(map, mapDisplay);
    }
}

void FormatGroupLimit(int client, const char[] group, char[] text, int maxlen) {
    int limit = GetGroupPlayerLimitBroken(group);
    if (limit > 0) {
        Format(text, maxlen, "%T", "Group_Min_Players", client, limit);
    } else {
        Format(text, maxlen, "%T", "Group_Max_Players", client, -limit);
    }
}

public int H_NomGroup(Menu m, MenuAction a, int p1, int p2) {
    if (a == MenuAction_Select) {
        char g[64];
        m.GetItem(p2, g, sizeof(g));

        Menu m2 = new Menu(H_NomMap);
        char title[128];
        Format(title, sizeof(title), "%T", "Menu_Title_Nominate_Map", p1, g);
        m2.SetTitle("%s", title);

        ArrayList al = GetGroupMenuMaps(g);
        if (al == null) {
            CPrintToChat(p1, "%s%T", CHAT_PREFIX, "Group_Unavailable_Reloaded", p1, g);
            DebugLog("Nomination group '%s' unavailable for client %d (menu stale after reload).", g, p1);
            delete m2;
            return 0;
        }

        ArrayList nominated = GetNominatedMaps();
        ArrayList available = GetAvailableGroups();
        for (int i = 0; i < al.Length; i++) {
            char map[64];
            al.GetString(i, map, sizeof(map));
            AddNominateItem(m2, p1, map, nominated, available);
        }
        delete available;
        delete nominated;
        delete al;
        m2.Display(p1, 20);
    } else if (a == MenuAction_End) {
        delete m;
    }
    return 0;
}

public int H_NomMap(Menu m, MenuAction a, int p1, int p2) {
    if (a == MenuAction_Select) {
        char map[64];
        m.GetItem(p2, map, sizeof(map));
        NominateMap(p1, map);
    } else if (a == MenuAction_End) {
        delete m;
    }
    return 0;
}

void NominateMap(int client, const char[] map) {
    // Also checked here: the menu can still be open when it is turned off.
    if (!g_cvNominateEnable.BoolValue) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Disabled", client);
        return;
    }

    char steam[32], mapDisplay[64], workshopId[32], workshopMap[64];
    GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));

    if (!GetWorkshopInfoForEntry(map, workshopId, sizeof(workshopId), workshopMap, sizeof(workshopMap))) {
        bool valid = IsMapValid(map);
        if (g_cvStrictMapValidation.BoolValue && !valid) {
            CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_Invalid_Map", client, mapDisplay);
            LogError("UMI: Nomination blocked for invalid map '%s'.", map);
            return;
        }
        if (!valid) {
            DebugLog("Nomination map '%s' accepted in soft validation mode.", map);
        }
    } else {
        DebugLog("Nomination workshop entry '%s' (%s).", mapDisplay, workshopId);
    }

    if (!GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), true)) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Nominate_SteamID_NotReady", client);
        return;
    }
    g_smPlayerNoms.SetString(steam, map);

    char grp[64];
    g_smMapToGroup.GetString(map, grp, sizeof(grp));
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            CPrintToChat(i, "%s%T", CHAT_PREFIX, "Map_Nominated", i, client, mapDisplay, grp);
        }
    }
}

public Action Listener_Chat(int client, const char[] cmd, int argc) {
    if (client <= 0 || client > MaxClients) {
        return Plugin_Continue;
    }

    char t[80];
    GetCmdArgString(t, sizeof(t));
    StripQuotes(t);
    TrimString(t);

    if (StrEqual(t, "rtv", false)) {
        Cmd_RTV(client, 0);
    } else if (StrEqual(t, "unrtv", false)) {
        Cmd_UnRTV(client, 0);
    } else if (StrEqual(t, "nominate", false) || strncmp(t, "nominate ", 9, false) == 0) {
        char query[64];
        strcopy(query, sizeof(query), t[8]);
        StartNominate(client, query);
    } else if (StrEqual(t, "nomlist", false)) {
        Cmd_NomList(client, 0);
    }
    return Plugin_Continue;
}

public Action Timer_CheckTime(Handle t) {
    int tl;
    if (!GetMapTimeLeft(tl)) {
        return Plugin_Continue;
    }

    // GetMapTimeLeft() reports a negative value both when the limit has expired
    // and when there is no limit at all, so the limit itself has to be checked.
    int timelimit;
    if (!GetMapTimeLimit(timelimit) || timelimit <= 0) {
        return Plugin_Continue;
    }

    // The countdown comes on top, so the vote still opens at the chosen time.
    float voteWindow = g_cvVoteTime.FloatValue * 60.0;
    if (voteWindow > 0.0) {
        voteWindow += g_cvVoteWarning.FloatValue;
    }

    // Players can join after the limit ran out on an empty server. The game
    // normally restarts the clock then, so only vote if it stays expired.
    if (tl <= 0 && voteWindow > 0.0 && HasPlayersInTeams()) {
        g_iExpiredChecks++;
    } else {
        g_iExpiredChecks = 0;
    }

    bool voteTime = (tl > 0 && float(tl) <= voteWindow) || g_iExpiredChecks >= EXPIRED_CHECKS_BEFORE_VOTE;
    if (voteTime && !g_bVoteActive && !g_bAutoVoteFired) {
        // SourceMod timers keep running while the server hibernates, so an
        // empty server would otherwise vote with no voters and jump to a
        // random map every time the limit runs out.
        if (g_cvEmptySkipVote.BoolValue && !HasHumanPlayers()) {
            return Plugin_Continue;
        }
        if (StrEqual(g_sNextMap, "")) {
            if (StartVote(2)) {
                g_bAutoVoteFired = true;
            } else {
                DebugLog("Auto-vote trigger skipped because phase 1 could not start.");
            }
            return Plugin_Continue;
        }
    }

    if (tl <= 0 && !StrEqual(g_sNextMap, "")) {
        // The limit usually runs out in the middle of a round, so let it end.
        // With nobody playing there may be no round end to wait for.
        if (HasPlayersInTeams()) {
            g_bChangeOnRoundEnd = true;
        } else {
            ScheduleMapJump(1.0);
        }
    }
    return Plugin_Continue;
}

public Action Timer_Jump(Handle t) {
    if (t == g_hMapJumpTimer) {
        g_hMapJumpTimer = null;
    }
    g_bMapChangeScheduled = false;

    if (StrEqual(g_sNextMap, "")) {
        return Plugin_Stop;
    }

    if (IsVoteInProgress()) {
        CancelVote();
    }

    if (g_bNextMapIsWorkshop) {
        if (!TryChangeToWorkshopMap(g_sNextWorkshopId, g_sNextMapTarget)) {
            LogError("UMI: Workshop map change failed for '%s' (id=%s).", g_sNextMap, g_sNextWorkshopId);
            DropNextMap();
        }
        return Plugin_Handled;
    }

    if (g_sNextMapTarget[0] == '\0') {
        LogError("UMI: No map target set for next map '%s'.", g_sNextMap);
        DropNextMap();
        return Plugin_Stop;
    }

    char resolved[PLATFORM_MAX_PATH];
    if (FindMap(g_sNextMapTarget, resolved, sizeof(resolved)) == FindMap_NotFound) {
        LogError("UMI: Map '%s' was not found on the server; map change canceled.", g_sNextMapTarget);
        DropNextMap();
        return Plugin_Stop;
    }

    ForceChangeLevel(g_sNextMapTarget, "UMI Change");
    return Plugin_Handled;
}

public Action Event_RoundEnd(Event e, const char[] n, bool d) {
    if (g_bChangeOnRoundEnd && !IsGameCommencing(e, n)) {
        ScheduleMapJump(2.0);
    }
    return Plugin_Continue;
}

// Counter-Strike also fires round_end when the match restarts because both
// teams have players again. No round was played, so it does not count.
bool IsGameCommencing(Event event, const char[] name) {
    if (!StrEqual(name, "round_end")) {
        return false;
    }

    switch (GetEngineVersion()) {
        case Engine_CSS: return event.GetInt("reason") == 15;
        case Engine_CSGO: return event.GetInt("reason") == 16;
    }
    return false;
}

int GetRealCount() {
    int c = 0;
    for (int i = 1; i <= MaxClients; i++) {
        if (IsClientInGame(i) && !IsFakeClient(i)) {
            c++;
        }
    }
    return (c == 0) ? 1 : c;
}

// ==========================================
// MENU DE ADMIN: SETEAR SIGUIENTE MAPA
// ==========================================
void ShowAdminSetNextGroupMenu(int client) {
    if (g_alGroupNames.Length == 0) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "No_Groups_Loaded", client);
        return;
    }

    Menu m = new Menu(H_AdminSetNextGroup);
    char title[128];
    Format(title, sizeof(title), "%T", "Admin_Menu_SetNext", client);
    m.SetTitle("%s", title);
    for (int i = 0; i < g_alGroupNames.Length; i++) {
        char n[64];
        g_alGroupNames.GetString(i, n, sizeof(n));
        m.AddItem(n, n);
    }
    m.Display(client, MENU_TIME_FOREVER);
}

public int H_AdminSetNextGroup(Menu m, MenuAction a, int p1, int p2) {
    if (a == MenuAction_Select) {
        char g[64];
        m.GetItem(p2, g, sizeof(g));
        ShowAdminSetNextMapMenu(p1, g);
    } else if (a == MenuAction_End) {
        delete m;
    }
    return 0;
}

void ShowAdminSetNextMapMenu(int client, const char[] group) {
    Menu m = new Menu(H_AdminSetNextMap);
    char title[128];
    Format(title, sizeof(title), "%T", "Admin_Menu_SetNext", client);
    m.SetTitle("%s", title);

    ArrayList al = GetGroupMenuMaps(group);
    if (al == null) {
        CPrintToChat(client, "%s%T", CHAT_PREFIX, "Group_Unavailable_Reloaded", client, group);
        DebugLog("Admin group '%s' unavailable for client %d (menu stale after reload).", group, client);
        delete m;
        return;
    }

    for (int i = 0; i < al.Length; i++) {
        char map[64];
        char mapDisplay[64];
        al.GetString(i, map, sizeof(map));
        GetMapEntryDisplayName(map, mapDisplay, sizeof(mapDisplay));
        m.AddItem(map, mapDisplay);
    }
    delete al;
    strcopy(g_sAdminSelectedGroup[client], sizeof(g_sAdminSelectedGroup[]), group);
    m.ExitButton = true;
    m.Display(client, MENU_TIME_FOREVER);
}

public int H_AdminSetNextMap(Menu m, MenuAction a, int p1, int p2) {
    if (a == MenuAction_Select) {
        char map[64];
        m.GetItem(p2, map, sizeof(map));
        strcopy(g_sAdminSelectedMap[p1], sizeof(g_sAdminSelectedMap[]), map);
        ShowAdminSetNextTimingMenu(p1);
    } else if (a == MenuAction_End) {
        delete m;
    }
    return 0;
}

void ShowAdminSetNextTimingMenu(int client) {
    Menu m = new Menu(H_AdminSetNextTiming);
    char title[128];
    char selectedDisplay[64];
    GetMapEntryDisplayName(g_sAdminSelectedMap[client], selectedDisplay, sizeof(selectedDisplay));
    Format(title, sizeof(title), "%T\n ", "Admin_Menu_SetNext_Timing", client, selectedDisplay);
    m.SetTitle("%s", title);

    char opt1[64], opt2[64], opt3[64];
    Format(opt1, sizeof(opt1), "%T", "Admin_Menu_Timing_Now", client);
    Format(opt2, sizeof(opt2), "%T", "Admin_Menu_Timing_Round", client);
    Format(opt3, sizeof(opt3), "%T", "Admin_Menu_Timing_MapEnd", client);

    m.AddItem("now", opt1);
    m.AddItem("round", opt2);
    m.AddItem("mapend", opt3);
    m.ExitButton = true;
    m.Display(client, MENU_TIME_FOREVER);
}

public int H_AdminSetNextTiming(Menu m, MenuAction a, int p1, int p2) {
    if (a == MenuAction_Select) {
        char info[32];
        m.GetItem(p2, info, sizeof(info));

        char mapEntry[64];
        strcopy(mapEntry, sizeof(mapEntry), g_sAdminSelectedMap[p1]);

        if (g_bVoteActive) {
            CancelVoteMenu();
            ResetVoteFlowState();
        }

        CancelScheduledMapJump();
        CapturePreviousNextMap();
        SetNextMapSelection(mapEntry);
        strcopy(g_sNextGroup, sizeof(g_sNextGroup), g_sAdminSelectedGroup[p1]);
        if (g_bNextMapIsWorkshop) {
            DebugLog("Admin selected workshop next map '%s' (id=%s, fallback='%s').", g_sNextMap, g_sNextWorkshopId, g_sNextMapTarget);
            SyncWorkshopNextMap();
        }
        if (!g_bNextMapIsWorkshop && !SetNextMap(g_sNextMapTarget)) {
            LogError("UMI: SetNextMap failed for admin-selected map '%s'.", g_sNextMapTarget);
        }
        ResetRTVState();

        bool changeNow = StrEqual(info, "now");
        if (changeNow) {
            g_bChangeOnRoundEnd = false;
        } else if (StrEqual(info, "round")) {
            g_bChangeOnRoundEnd = true;
        } else if (StrEqual(info, "mapend")) {
            g_bChangeOnRoundEnd = false;
        }

        for (int i = 1; i <= MaxClients; i++) {
            if (IsClientInGame(i) && !IsFakeClient(i)) {
                char tStr[64];
                if (StrEqual(info, "now")) {
                    Format(tStr, sizeof(tStr), "%T", "Admin_Menu_Timing_Now", i);
                } else if (StrEqual(info, "round")) {
                    Format(tStr, sizeof(tStr), "%T", "Admin_Menu_Timing_Round", i);
                } else {
                    Format(tStr, sizeof(tStr), "%T", "Admin_Menu_Timing_MapEnd", i);
                }

                CPrintToChat(i, "%s%T", CHAT_PREFIX, "Admin_Action_SetNext", i, g_sNextMap, tStr);
            }
        }

        if (changeNow) {
            ScheduleMapJump(MIN_MAP_CHANGE_DELAY);
        }
    } else if (a == MenuAction_End) {
        delete m;
    }
    return 0;
}
