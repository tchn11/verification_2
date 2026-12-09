/* Individual ELCAN update, revision 0.2, at the command level.
 * The target starts in the bootloader with a valid old application.
 * Two logical blocks represent the complete new image.
 */
#define IMAGE_BLOCKS 2
#define ATTEMPTS 3

#define NOMINAL 1
#define WRONG_SESSION 2
#define EARLY_ERASE 3
#define BAD_MANIFEST 4
#define BAD_BLOCK_CRC 5
#define OUT_OF_ORDER 6
#define LOST_FIRST_REPLY 7
#define LOST_ALL_REPLIES 8
#define EARLY_VERIFY 9
#define BAD_IMAGE_CRC 10
#define EARLY_COMMIT 11

mtype = {
    OPEN, SET_MANIFEST, ERASE, WRITE_BLOCK, VERIFY_IMAGE, COMMIT, EXIT,
    GET_STATE, GET_INFO, STOP,
    OK, BAD_SESSION, BAD_STATE, BAD_DATA, BAD_OFFSET, BAD_XID, NO_REPLY
};

/* Command, XID, logical block index, correct SID/TOKEN, valid data/CRC. */
chan requests = [1] of { mtype, byte, byte, bool, bool };
/* XID, status, target offset in blocks, application mode. */
chan replies = [1] of { byte, mtype, byte, bool };

byte scenario;
bool witnessed;

/* Bootloader state. Persistent journal and Flash are modeled logically. */
bool session_open;
bool manifest_ok;
bool old_valid = true;
bool invalidation_done;
bool erased;
byte next_block;
bool verified;
bool image_crc_ok;
bool new_valid;
bool app_running;

/* Observable effects, including a write that stores the same value again. */
byte writes[IMAGE_BLOCKS];
byte erase_count;
byte commit_count;
bool erase_saw_invalid;
bool request_checked;
bool had_matching_session;
bool had_manifest;
bool exact_repeat;
bool bad_write_crc;
byte effects_before;
byte erases_before;
byte offset_before;
#define FLASH_EFFECTS (erase_count + writes[0] + writes[1] + commit_count)

/* Host observers. The PC may lag behind the target after a lost reply. */
byte confirmed;
byte confirmed_before_send;
byte lost_count;
bool waiting_lost_reply;
bool retries_exhausted;
bool diagnosis_done;
bool update_sent_after_exhaustion;
bool pc_success;
bool pc_finished;

active proctype Bootloader()
{
    mtype cmd, status, cached_cmd, cached_status;
    byte xid, block;
    bool matching_token, valid_data;
    byte cached_xid, cached_block, cached_offset;
    bool cached_data, cached_token, lost;

    do
    :: requests?cmd, xid, block, matching_token, valid_data ->
        if
        :: cmd == STOP -> break
        :: else ->
            d_step {
                request_checked = false;
                had_matching_session = session_open && matching_token;
                had_manifest = manifest_ok;
                effects_before = FLASH_EFFECTS;
                erases_before = erase_count;
                offset_before = next_block;
                bad_write_crc = cmd == WRITE_BLOCK && !valid_data;
                exact_repeat = had_matching_session && xid == cached_xid &&
                    cmd == cached_cmd && block == cached_block &&
                    valid_data == cached_data && matching_token == cached_token;

                if
                :: cmd == GET_STATE || cmd == GET_INFO -> status = OK
                :: exact_repeat -> status = cached_status
                :: cmd == OPEN && !session_open && !app_running && matching_token ->
                    session_open = true;
                    status = OK
                :: !had_matching_session -> status = BAD_SESSION
                :: xid <= cached_xid -> status = BAD_XID
                :: else ->
                    if
                    :: cmd == SET_MANIFEST && !erased ->
                        if
                        :: valid_data -> manifest_ok = true; status = OK
                        :: else -> status = BAD_DATA
                        fi
                    :: cmd == ERASE && manifest_ok && !erased ->
                        /* Journal INVALID is committed before the erase. */
                        old_valid = false;
                        invalidation_done = true;
                        erase_saw_invalid = invalidation_done && !old_valid && !new_valid;
                        erase_count++;
                        erased = true;
                        status = OK
                    :: cmd == WRITE_BLOCK && erased && !verified ->
                        if
                        :: !valid_data -> status = BAD_DATA
                        :: valid_data && block == next_block && block < IMAGE_BLOCKS ->
                            writes[block]++;
                            next_block++;
                            status = OK
                        :: else -> status = BAD_OFFSET
                        fi
                    :: cmd == VERIFY_IMAGE && next_block == IMAGE_BLOCKS ->
                        image_crc_ok = valid_data;
                        if
                        :: image_crc_ok -> verified = true; status = OK
                        :: else -> status = BAD_DATA
                        fi
#ifdef BROKEN_COMMIT
                    /* Deliberate demonstration defect in the teaching model. */
                    :: cmd == COMMIT && erased && !new_valid ->
                        printf("DEMO early COMMIT: blocks=%d\n", next_block);
#else
                    :: cmd == COMMIT && verified && !new_valid ->
#endif
                        new_valid = true;
                        commit_count++;
                        status = OK
                    :: cmd == EXIT && new_valid && verified ->
                        session_open = false;
                        app_running = true;
                        status = OK
                    :: else -> status = BAD_STATE
                    fi
                fi;

                if
                :: cmd != GET_STATE && cmd != GET_INFO && matching_token &&
                    session_open && xid > cached_xid ->
                    cached_cmd = cmd;
                    cached_xid = xid;
                    cached_block = block;
                    cached_data = valid_data;
                    cached_token = matching_token;
                    cached_status = status;
                    cached_offset = next_block
                :: else -> skip
                fi;
                request_checked = true;
                lost = cmd == WRITE_BLOCK && block == 0 &&
                    (scenario == LOST_ALL_REPLIES ||
                     (scenario == LOST_FIRST_REPLY && !exact_repeat));
            };

            /* NO_REPLY is a control event for the model, not an ELCAN reply. */
            if
            :: lost ->
                printf("Link: reply to XID=%d lost\n", xid);
                replies!xid, NO_REPLY, 0, false
            :: !lost && exact_repeat -> replies!xid, status, cached_offset, app_running
            :: else -> replies!xid, status, next_block, app_running
            fi
        fi
    od
}

/* One outstanding request. Transport outcomes are delivered to the owner
 * of the current attempt, so the model need not use Promela's global timeout.
 */
inline exchange(cmd, block, matching, data_ok)
{
    xid++;
    attempt = 0;
    confirmed_before_send = confirmed;
    do
    :: attempt < ATTEMPTS ->
        attempt++;
        if
        :: retries_exhausted && cmd != GET_STATE && cmd != GET_INFO ->
            update_sent_after_exhaustion = true
        :: else -> skip
        fi;
        requests!cmd, xid, block, matching, data_ok;
        replies?eval(xid), result, target_offset, target_app;
        if
        :: result == NO_REPLY ->
            waiting_lost_reply = true;
            lost_count++;
            printf("PC: timeout for XID=%d, attempt=%d\n", xid, attempt)
        :: else ->
            waiting_lost_reply = false;
            break
        fi
    :: else ->
        retries_exhausted = true;
        break
    od
}

active proctype PC()
{
    byte xid, attempt, target_offset, block;
    mtype result;
    bool target_app;
    bool data_ok;

#ifdef ONLY_EARLY_COMMIT
    scenario = EARLY_COMMIT;
#else
    if
    :: scenario = NOMINAL
    :: scenario = WRONG_SESSION
    :: scenario = EARLY_ERASE
    :: scenario = BAD_MANIFEST
    :: scenario = BAD_BLOCK_CRC
    :: scenario = OUT_OF_ORDER
    :: scenario = LOST_FIRST_REPLY
    :: scenario = LOST_ALL_REPLIES
    :: scenario = EARLY_VERIFY
    :: scenario = BAD_IMAGE_CRC
    :: scenario = EARLY_COMMIT
    fi;
#endif

    exchange(OPEN, 0, true, true);
    if
    :: result != OK -> goto finish
    :: scenario == EARLY_ERASE -> exchange(ERASE, 0, true, true); goto finish
    :: else -> skip
    fi;

    data_ok = scenario != BAD_MANIFEST;
    exchange(SET_MANIFEST, 0, true, data_ok);
    if
    :: result != OK -> goto finish
    :: else -> skip
    fi;
    exchange(ERASE, 0, true, true);
    if
    :: result != OK -> goto finish
    :: scenario == WRONG_SESSION ->
        exchange(WRITE_BLOCK, 0, false, true); goto finish
    :: scenario == OUT_OF_ORDER ->
        exchange(WRITE_BLOCK, 1, true, true); goto finish
    :: else -> skip
    fi;

    do
    :: block < IMAGE_BLOCKS ->
        data_ok = scenario != BAD_BLOCK_CRC;
        exchange(WRITE_BLOCK, block, true, data_ok);
        if
        :: retries_exhausted ->
            exchange(GET_STATE, 0, true, true);
            diagnosis_done = result == OK;
            goto finish
        :: result == OK && target_offset == block + 1 ->
            confirmed = target_offset;
            block++
        :: else -> goto finish
        fi;
        if
        :: block == 1 && scenario == EARLY_VERIFY ->
            exchange(VERIFY_IMAGE, 0, true, true); goto finish
        :: block == 1 && scenario == EARLY_COMMIT ->
            exchange(COMMIT, 0, true, true); goto finish
        :: else -> skip
        fi
    :: else -> break
    od;

    data_ok = scenario != BAD_IMAGE_CRC;
    exchange(VERIFY_IMAGE, 0, true, data_ok);
    if
    :: result != OK -> goto finish
    :: else -> skip
    fi;
    exchange(COMMIT, 0, true, true);
    if
    :: result != OK -> goto finish
    :: else -> skip
    fi;
    exchange(EXIT, 0, true, true);
    if
    :: result != OK -> goto finish
    :: else -> skip
    fi;
    exchange(GET_INFO, 0, false, true);
    pc_success = result == OK && target_app;

finish:
    skip;
    /* A witness requires the expected outcome, not just the scenario ID.
     * The runner checks reachability separately from the protocol LTL claims.
     */
    d_step {
        if
        :: scenario == NOMINAL ->
            witnessed = pc_success && new_valid && confirmed == 2 && lost_count == 0
        :: scenario == WRONG_SESSION ->
            witnessed = result == BAD_SESSION && next_block == 0 && FLASH_EFFECTS == 1
        :: scenario == EARLY_ERASE ->
            witnessed = result == BAD_STATE && erase_count == 0 && old_valid
        :: scenario == BAD_MANIFEST ->
            witnessed = result == BAD_DATA && erase_count == 0 && old_valid
        :: scenario == BAD_BLOCK_CRC ->
            witnessed = result == BAD_DATA && next_block == 0 && FLASH_EFFECTS == 1
        :: scenario == OUT_OF_ORDER ->
            witnessed = result == BAD_OFFSET && next_block == 0 && FLASH_EFFECTS == 1
        :: scenario == LOST_FIRST_REPLY ->
            witnessed = pc_success && confirmed == 2 && lost_count == 1 &&
                writes[0] == 1 && writes[1] == 1
        :: scenario == LOST_ALL_REPLIES ->
            witnessed = diagnosis_done && target_offset == 1 && lost_count == ATTEMPTS &&
                confirmed == 0 && !pc_success && writes[0] == 1 && writes[1] == 0
        :: scenario == EARLY_VERIFY ->
            witnessed = result == BAD_STATE && next_block == 1 && !verified && !new_valid
        :: scenario == BAD_IMAGE_CRC ->
            witnessed = result == BAD_DATA && next_block == 2 && !verified && !new_valid
        :: scenario == EARLY_COMMIT ->
            witnessed = result == BAD_STATE && next_block == 1 && !new_valid
        fi;
        pc_finished = true;
    };
    requests!STOP, 0, 0, false, false
}
