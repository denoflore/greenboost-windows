# SPDX-License-Identifier: GPL-2.0-only
# Called by apply.ps1; exact anchors are for upstream llama.cpp b12019.
Edit-Exact 'ggml/src/ggml-backend.cpp' {
    Replace-One '            // check if we should start a new split based on the sources of the current node' @'
            if (getenv("GREENBOOST_CUDA_ONLY") && node->op != GGML_OP_NONE) {
                auto device = ggml_backend_get_device(sched->backends[node_backend_id]);
                auto reg = device ? ggml_backend_dev_backend_reg(device) : nullptr;
                if (!reg || strcmp(ggml_backend_reg_name(reg), "CUDA") != 0)
                    GGML_ABORT("GreenBoost: CUDA cannot execute %s (%s); CPU computation is disabled",
                               node->name, ggml_op_name(node->op));
            }
            // check if we should start a new split based on the sources of the current node
'@
}
Edit-Exact 'common/sampling.cpp' {
    Replace-One ("    gsmpl->set_logits(ctx, idx);"+$lf+$lf+"    // Check if a backend sampler") @'
    if (std::getenv("GREENBOOST_CUDA_ONLY")) {
        if (grmr || rbudget) GGML_ABORT("GreenBoost: grammar/reasoning samplers are outside the CUDA greedy profile");
        id = llama_get_sampled_token_ith(ctx, idx);
        if (id == LLAMA_TOKEN_NULL) GGML_ABORT("GreenBoost: CUDA sampling unavailable; CPU sampling is disabled");
        return id;
    }
    gsmpl->set_logits(ctx, idx);

    // Check if a backend sampler
'@
}
Edit-Exact 'common/speculative.cpp' {
    # Restrict changes to the two explicitly supported speculation engines.
    foreach($kind in @('simple','mtp')) {
        $all=$script:body
        $start=$all.IndexOf("struct common_speculative_impl_draft_$kind :")
        $end=$all.IndexOf('struct common_speculative_impl_', $start+10)
        if($start -lt 0 -or $end -lt 0){throw "Missing speculative engine $kind"}
        $script:body=$all.Substring($start,$end-$start)
        if($kind -eq 'simple') {
            Replace-One '    std::vector<common_sampler_ptr> smpls;' @'
    std::vector<common_sampler_ptr> smpls;
    std::vector<llama_sampler *> gb_chains;
    ~common_speculative_impl_draft_simple() override {
        for (size_t i=0;i<gb_chains.size();++i) {
            llama_set_sampler(params.ctx_dft,(llama_seq_id)i,nullptr);
            llama_sampler_free(gb_chains[i]);
        }
    }
'@
            Replace-One '        batch = common_batch(ctx_dft);' @'
        batch = common_batch(ctx_dft);
        if (std::getenv("GREENBOOST_CUDA_ONLY")) {
            for (llama_seq_id i=0;i<(llama_seq_id)n_seq;++i) {
                auto *chain=llama_sampler_chain_init(llama_sampler_chain_default_params());
                llama_sampler_chain_add(chain,llama_sampler_init_greedy());
                if (!llama_set_sampler(ctx_dft,i,chain)) GGML_ABORT("GreenBoost: draft CUDA greedy sampler unavailable");
                gb_chains.push_back(chain);
            }
        }
'@
        } else {
            Replace-One '                llama_sampler_chain_add(chain, llama_sampler_init_top_k(10));' @'
                llama_sampler_chain_add(chain, std::getenv("GREENBOOST_CUDA_ONLY") ?
                        llama_sampler_init_greedy() : llama_sampler_init_top_k(10));
'@
            Replace-One '                    SPC_WRN("backend offload failed for seq_id=%d; using CPU sampler\n", (int) seq_id);' @'
                    if (std::getenv("GREENBOOST_CUDA_ONLY")) GGML_ABORT("GreenBoost: MTP CUDA greedy sampler unavailable");
                    SPC_WRN("backend offload failed for seq_id=%d; using CPU sampler\n", (int) seq_id);
'@
        }
        Replace-One '                const auto * cur_p = common_sampler_get_candidates(smpl, true);' @'
                const bool gb_greedy=std::getenv("GREENBOOST_CUDA_ONLY")!=nullptr;
                const auto * cur_p = gb_greedy ? nullptr : common_sampler_get_candidates(smpl, true);
'@
        Replace-One '                for (int k = 0; k < std::min(3, (int) cur_p->size); ++k) {' '                for (int k = 0; cur_p && k < std::min(3, (int) cur_p->size); ++k) {'
        Replace-One '                const llama_token id = dparams.at(seq_id).result_q ? id_sampled : cur_p->data[0].id;' '                const llama_token id = (gb_greedy || dparams.at(seq_id).result_q) ? id_sampled : cur_p->data[0].id;'
        Replace-One '                if (cur_p->data[0].p < params.p_min) {' '                if (!gb_greedy && cur_p->data[0].p < params.p_min) {'
        $script:body=$all.Substring(0,$start)+$script:body+$all.Substring($end)
    }
    Replace-One '    // Compute the implementations to use based on the config and their order of preference' @'
    if (std::getenv("GREENBOOST_CUDA_ONLY")) {
        if (params.draft.probabilistic || params.draft.p_min!=0 || !params.draft.backend_sampling)
            GGML_ABORT("GreenBoost: speculation requires greedy CUDA drafting with p-min 0");
        for (auto type:params.types) if(type!=COMMON_SPECULATIVE_TYPE_NONE && type!=COMMON_SPECULATIVE_TYPE_DRAFT_SIMPLE && type!=COMMON_SPECULATIVE_TYPE_DRAFT_MTP)
            GGML_ABORT("GreenBoost: this profile supports draft-simple and draft-mtp only");
    }
    // Compute the implementations to use based on the config and their order of preference
'@
}
Edit-Exact 'examples/speculative-simple/speculative-simple.cpp' {
    Replace-One '    const llama_vocab * vocab = llama_model_get_vocab(model_tgt);' @'
    if (!model_tgt || !ctx_tgt) { LOG_ERR("Target model/context creation failed\n"); return 1; }
    const llama_vocab * vocab = llama_model_get_vocab(model_tgt);
'@
    Replace-One '    llama_context * ctx_dft = params.speculative.draft.ctx_dft;' @'
    llama_context * ctx_dft = params.speculative.draft.ctx_dft;
    if (std::getenv("GREENBOOST_CUDA_ONLY") && !ctx_dft) {
        LOG_ERR("GreenBoost: draft/MTP context creation failed; check model/head compatibility and memory\n");
        return 1;
    }
'@
    Replace-One '    if (params.n_predict < -1) {' @'
    if (std::getenv("GREENBOOST_CUDA_ONLY") &&
        (!params.sampling.backend_sampling || params.sampling.temp!=0.0f ||
         params.sampling.samplers!=std::vector<common_sampler_type>{COMMON_SAMPLER_TYPE_TEMPERATURE})) {
        LOG_ERR("GreenBoost requires --backend-sampling --samplers temperature --temp 0\n");
        return 1;
    }
    if (params.n_predict < -1) {
'@
    Replace-One '    if (llama_n_ctx(ctx_tgt) < (uint32_t) inp.size()) {' @'
    if (inp.empty()) { LOG_ERR("Empty tokenised prompt\n"); return 1; }
    if (llama_n_ctx(ctx_tgt) < (uint32_t) inp.size()) {
'@
    Replace-One '        llama_process(ctx_tgt, LLAMA_PROCESS_TYPE_DECODE, batch_prompt.get());' '        if (llama_process(ctx_tgt, LLAMA_PROCESS_TYPE_DECODE, batch_prompt.get()) != 0) return 1;'
    Replace-One '            llama_process(ctx_tgt, LLAMA_PROCESS_TYPE_DECODE, batch_tgt.get());' '            if (llama_process(ctx_tgt, LLAMA_PROCESS_TYPE_DECODE, batch_tgt.get()) != 0) return 1;'
    Replace-One ('            LOG_ERR("%s", "failed to process speculative batch\n");'+$lf+'            break;') ('            LOG_ERR("%s", "failed to process speculative batch\n");'+$lf+'            return 1;')
    Replace-One '        if ((params.n_predict >= 0 && n_predict > params.n_predict) || has_eos) {' '        if ((params.n_predict >= 0 && n_predict >= params.n_predict) || has_eos) {'
}
