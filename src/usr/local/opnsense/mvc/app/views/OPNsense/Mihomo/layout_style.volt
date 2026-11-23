<style>
    .mihomo-section-head, .mihomo-controls, .mihomo-option {
        display: flex;
        align-items: center;
        flex-wrap: wrap;
        gap: 8px;
    }
    .mihomo-section-head { justify-content: space-between; padding: 12px 14px; }
    .mihomo-section-head h3, .mihomo-section-head h4 { margin: 0; }
    .mihomo-section-head h3 { font-size: 1.5em; font-weight: 600; }
    .mihomo-section-head h4 { font-size: 1.2em; font-weight: 600; }
    .mihomo-section-head .mihomo-health { display: flex; flex-wrap: wrap; gap: 8px 20px; margin: 0; }
    .mihomo-health > div { display: grid; }
    .mihomo-health dt { font-size: 0.9em; font-weight: normal; }
    .mihomo-health dd { grid-row: 1; margin: 0; font-size: 1.45em; font-weight: bold; font-variant-numeric: tabular-nums; }
    .mihomo-proxy-panel { container-type: inline-size; }
    .mihomo-proxy-panel > .tab-content { padding: 12px 14px; }
    .mihomo-proxy-panel [role="status"]:empty { margin: 0; }
    .mihomo-proxy-panel .mihomo-search { width: 18em; max-width: 100%; }
    .mihomo-proxy-panel .mihomo-controls > .form-control { width: auto; max-width: 100%; }
    .mihomo-proxy-panel .checkbox { margin: 0; }
    .mihomo-proxy-panel #proxy-groups { padding: 12px 0; }
    .mihomo-proxy-panel #proxy-groups > .row { margin-inline: 0; }
    #stop-proxy-tests:disabled { display: none; }
    .mihomo-disclosure { cursor: pointer; }
    .mihomo-disclosure .fa-chevron-right { font-size: 0.8em; }
    details[open] > .mihomo-disclosure .fa-chevron-right { transform: rotate(90deg); }
    @container (max-width: 34em) {
        .mihomo-proxy-panel .mihomo-search { width: 100%; }
        .mihomo-proxy-panel .nav-tabs > li { width: 50%; }
    }
    #proxy-groups .list-group { container-type: inline-size; }
    @container (max-width: 28em) {
        #proxy-groups .list-group-item { flex-wrap: wrap; }
        /* Reserve the first row for the favorite and node name. */
        #proxy-groups .cmd-select { flex-basis: calc(100% - 4em) !important; }
    }
    @media (pointer: coarse) {
        .mihomo-option button, .mihomo-disclosure { min-block-size: 44px; }
    }
</style>
