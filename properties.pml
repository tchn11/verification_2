#include "elcan.pml"

/* An erase, write or commit needs a valid session at entry to the handler. */
ltl p01_requires_session {
    [] ((request_checked && FLASH_EFFECTS > effects_before) -> had_matching_session)
}

ltl p02_manifest_before_erase {
    [] ((request_checked && erase_count > erases_before) -> had_manifest)
}

ltl p03_invalid_before_erase {
    [] (erase_count > 0 -> erase_saw_invalid)
}

ltl p04_bad_crc_preserves_flash {
    [] ((request_checked && bad_write_crc) ->
        (FLASH_EFFECTS == effects_before && next_block == offset_before))
}

ltl p05_blocks_in_order {
    [] (writes[1] > 0 -> writes[0] > 0)
}

ltl p06_retry_does_not_write {
    [] ((writes[0] <= 1 && writes[1] <= 1) &&
        ((request_checked && exact_repeat) -> FLASH_EFFECTS == effects_before))
}

ltl p07_timeout_does_not_advance_pc {
    [] (waiting_lost_reply -> confirmed == confirmed_before_send)
}

ltl p08_verify_requires_complete_image {
    [] (verified -> (next_block == IMAGE_BLOCKS && image_crc_ok))
}

ltl p09_commit_requires_verified {
    [] (new_valid -> (verified && next_block == IMAGE_BLOCKS))
}

ltl p10_retries_lead_to_diagnosis {
    ([] (retries_exhausted -> <> diagnosis_done)) && ([] !update_sent_after_exhaustion)
}

/* Every scenario reaches a result, which may be rejection or diagnosis. */
ltl p11_run_finishes {
    <> pc_finished
}
