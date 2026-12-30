# frozen_string_literal: true

require 'digest/sha2'

module RHDL
  module Examples
    module SPARC64
      module Import
        # Reviewed two-state FPGA profile for freecores/sparc64soc at
        # 9ed5e6cd18839fc5f2c234d99d6696d4813aee1e. Never rewrite arbitrary
        # unknown literals. A new version of any affected file needs review.
        class SourceProfile
          OPEN_INPUTS = %w[
            dff_s.si dffe_s.si dffr_s.si dffre_s.si dffrl_async.si dffrle_s.si lsu_pcx_qmon.si
            bw_u1_soffm2_4x.sd lsu_rrobin_picker2.si lsu_dcache_lfsr.si lsu_dcache_lfsr.so
            mul64.si sparc_mul_dp.si
          ].freeze

          # FPGA_SYN and NO_SCAN leave these specific output pins undriven.
          # Resolve only reviewed definitions, never ports by suffix alone.
          DISABLED_SCAN = %w[
            bw_r_dcd bw_r_icd bw_r_idct bw_r_irf bw_r_rf16x32 bw_r_rf32x152b bw_r_rf32x80 bw_r_tlb_fpga
            cluster_header cpx_spc_rpt dff_s dffe_s dffr_s dffre_s dffrl_async dffrle_s fpu_add_ctl
            fpu_add_exp_dp fpu_add_frac_dp fpu_div_ctl fpu_div_exp_dp fpu_div_frac_dp fpu_in_ctl fpu_in_dp
            fpu_mul_ctl fpu_mul_exp_dp fpu_mul_frac_dp fpu_out_ctl fpu_out_dp lsu_dcdp lsu_dctl lsu_dctldp
            lsu_excpctl lsu_pcx_qmon lsu_qctl1 lsu_qctl2 lsu_qdp1 lsu_qdp2 lsu_rrobin_picker2 lsu_stb_ctl
            lsu_stb_ctldp lsu_stb_rwctl lsu_stb_rwdp lsu_tagdp lsu_tlbdp sparc_exu_alu sparc_exu_byp
            sparc_exu_div sparc_exu_ecc sparc_exu_ecl sparc_exu_rml sparc_ffu_ctl sparc_ffu_dp
            sparc_ifu_ctr5 sparc_ifu_dcl sparc_ifu_dec sparc_ifu_errctl sparc_ifu_errdp sparc_ifu_fdp
            sparc_ifu_ifqdp sparc_ifu_imd sparc_ifu_invctl sparc_ifu_lru4 sparc_ifu_milfsm
            sparc_ifu_rndrob sparc_ifu_sscan sparc_ifu_thrfsm sparc_ifu_wseldp sparc_mul_dp sparc_mul_top
            sparc_tlu_intctl sparc_tlu_intdp spu_ctl spu_lsurpt1 spu_madp test_stub_bist tlu_hyperv
            tlu_misctl tlu_mmu_ctl tlu_mmu_dp tlu_pib tlu_tcl tlu_tdp
          ].map { |mod| "#{mod}.so" }.freeze
          DISABLED_TEST_PINS = %w[
            bw_r_dcd.dcd_fuse_repair_en bw_r_dcd.dcd_fuse_repair_value bw_r_icd.icd_fuse_repair_en
            bw_r_icd.icd_fuse_repair_value bw_r_rf16x160.so_r bw_r_rf16x160.so_w sparc_ifu_mbist.mbist_so
          ].freeze
          BINDINGS = (OPEN_INPUTS + DISABLED_SCAN + DISABLED_TEST_PINS).to_h { |pin| [pin, 0] }.freeze

          UNUSED_OUTPUTS = %w[
            spc_sscan_so spc_scanout0 spc_scanout1 tst_ctu_mbist_done tst_ctu_mbist_fail
            spc_efc_ifuse_data spc_efc_dfuse_data
          ].freeze

          # Hash the common, syntax-normalized source before any two-state
          # changes. This guards the control and data flow around each literal.
          REVIEWED = {
            'T1-common/common/cluster_header.v' => '7a32d098cd27a162f9782cbc0261044e2a6d8aeaeb63e897bd5c098fc23b756f',
            'WB/wb_conbus_arb.v' => 'f6a955e4f39ef512bbeabcb5d4fc67ad1b4a8fc342313dbb9d830a550dbda1a5',
            'T1-common/common/swrvr_clib.v' => '217f7f6aba4f6c8e4f41a7af2ec86d0ad3270b9ca44666f35096814c60ce4bfb',
            'T1-common/common/swrvr_dlib.v' => 'ebbc9ba1961cbb752008c66f2c37389db7cacf40a6c04cb0a8c61614cbba3681',
            'T1-common/srams/bw_r_tlb_fpga.v' => 'ae75f52a11cb8afeed39a5e5f7da3c11c68e6bb273d2a87d852d267710c638cd',
            'T1-common/srams/bw_r_rf16x32.v' => '2eb592f87dec165ceec88279c3e611240ee59b90db1904bd0f0f9832c5821924',
            'T1-common/srams/bw_r_scm.v' => 'adc079a24a45136842f8c7e8ba975c085759e8b850a4b46c18ab81117ba3c6ec',
            'T1-common/srams/bw_r_irf.v' => '4a33b354dae37709a54b4bf73829467d3f277440545069c666507dfd2b1eb458',
            'T1-common/srams/bw_r_frf.v' => '8476ec2b6362d8ab69aeebfb485ed19803763ab25753e66e4681345a056b1df3',
            'T1-CPU/lsu/lsu_qctl1.v' => 'dbe1313ce2471bdb24b536fd9cb0f6287b419e7f7753e195b190a59808ddd081',
            'T1-CPU/lsu/lsu_qctl2.v' => 'cc7a8ffe7ac34d0ff509525583bca560a0bdc615728980d4a06481a966f8e590',
            'T1-CPU/lsu/lsu_excpctl.v' => 'e50a27f87c0ebd58c9c325a9af27be9dcd31c0abcc2b4da00f6e7276832c1867',
            'T1-CPU/mul/sparc_mul_dp.v' => 'dedb1b6bc29da527f5c919cb274e86b7639a14704e328928bcb356018479a45a',
            'T1-CPU/tlu/tlu_tcl.v' => '61099e0aeaaf713a000e4c64e78440076dee8d1dcc76f1cd6bb47061f1458b71',
            'T1-CPU/ffu/sparc_ffu_ctl.v' => 'ded21b70088d6b8f6e71f2d4ee295aa9adf9f4a8da3c389d35c866c6fa765280',
            'os2wb/s1_top.v' => '0d0cd6a8a1bde05240136cef6171346207f53effaf314ceb40278c9317049971',
            'os2wb/l1dir.v' => '2ac4fe6c24e487991941d2f208491031cd9450b9bb34250749bd1a095a7038de'
          }.freeze

          # Each location is an invalid/disabled result, never a condition or
          # comparison. The independent Verilator run uses the original RTL.
          INVALID_RESULTS = {
            'T1-common/common/swrvr_clib.v' => [
              [[580, 581, 593, *(630..635), *(676..688)], "1'bx", 'Invalid one-hot mux select']
            ],
            'T1-common/common/swrvr_dlib.v' => [
              [[48, 93, 94, 141, 142, 201, 202, 243], "1'bx", 'Invalid encoded or one-cold mux select']
            ],
            'T1-common/srams/bw_r_tlb_fpga.v' => [
              [[924], "43'bx", 'No TLB CAM match']
            ],
            'T1-common/srams/bw_r_rf16x32.v' => [
              [[233], "4'bx", 'Cache valid-bit read disabled']
            ],
            'T1-common/srams/bw_r_scm.v' => [
              [[317, 323, 329], "8'bxxxx_xxxx", 'CAM thread selector outside 0..3']
            ],
            'T1-common/srams/bw_r_irf.v' => [
              [[1281], "1'bx", 'Conflicting writes to the same integer register']
            ],
            'T1-common/srams/bw_r_frf.v' => [
              [[106], "1'bx", 'Conflicting read and write to floating point register file']
            ],
            'T1-CPU/lsu/lsu_qctl1.v' => [
              [[817], "2'bxx", 'No secondary load hit']
            ],
            'T1-CPU/lsu/lsu_qctl2.v' => [
              [[600], "6'bxx_xxxx", 'No CPX thread selected']
            ],
            'T1-CPU/lsu/lsu_excpctl.v' => [
              [[913], "9'hxxx", 'No memory exception selected']
            ],
            'T1-CPU/mul/sparc_mul_dp.v' => [
              [[98, 101], "64'hxx", 'Conflicting or absent multiplier operand selects']
            ],
            'T1-CPU/tlu/tlu_tcl.v' => [
              [[995], "3'bxxx", 'No trap-level thread selected'],
              [[1001], "4'bxxx", 'No interrupt-level thread selected'],
              [[3414], "3'bxxx", 'No reset cause selected']
            ],
            'T1-CPU/ffu/sparc_ffu_ctl.v' => [
              [[1532], "3'bxxx", 'No floating point trap selected']
            ]
          }.freeze

          attr_reader :tie_offs, :cycle_delays, :event_controls

          def initialize
            @tie_offs = []
            @cycle_delays = []
            @event_controls = []
          end

          def prepare(file, text)
            return text unless REVIEWED.key?(file)
            unless Digest::SHA256.hexdigest(text) == REVIEWED.fetch(file)
              raise ArgumentError, "Unreviewed SPARC64 simulation source: #{file}"
            end

            case file
            when 'T1-common/common/cluster_header.v'
              # Only the FPGA_SYN branch is active. Preserve the opposite-edge
              # sampling of reset and debug enable in the process below it.
              omit_delays(file, text, { 56 => 'assign #10 rclk = gclk;' },
                          'Cycle simulation propagates the FPGA cluster clock without physical skew')
            when 'WB/wb_conbus_arb.v'
              # Keep the nonblocking event and its asynchronous reset intact.
              omit_delays(file, text, { 89 => 'state <= #1 grant0;', 90 => 'state <= #1 next_state;' },
                          'Cycle simulation omits the Wishbone grant flop propagation delay')
            when 'os2wb/s1_top.v'
              # Both cores drive the same unused test outputs in the board
              # source. Open the sinks instead of choosing a winning core.
              UNUSED_OUTPUTS.each do |pin|
                text.gsub!(".#{pin}(#{pin})", ".#{pin}()")
                text.sub!(/^[ \t]*wire\s+#{pin};.*$/, '')
              end
              text
            when 'os2wb/l1dir.v'
              text.sub('wire [149:0] ILA_DATA;', "wire [149:0] ILA_DATA; assign ILA_DATA[149:130] = 20'b0;")
            else
              lines = text.lines
              INVALID_RESULTS.fetch(file).each do |locations, literal, reason|
                replacement = literal.tr('x', '0')
                locations.each do |line|
                  unless lines.fetch(line - 1).sub!(literal, replacement)
                    raise ArgumentError, "Missing SPARC64 tie-off at #{file}:#{line}"
                  end

                  @tie_offs << { 'file' => file, 'line' => line, 'before' => literal,
                                 'after' => replacement, 'reason' => reason }
                end
              end
              tlb_events(file, lines) if file == 'T1-common/srams/bw_r_tlb_fpga.v'
              lines.join
            end
          end

          private

          # The FPGA TLB samples the inhibit on both edges. Holding it
          # between edges is observable if scan changes during a lookup.
          # Keep the line ranges stable for links back to the pinned file.
          def tlb_events(file, lines)
            lines[374..377] = <<~SV.lines
              reg rst_tri_en_hi, rst_tri_en_lo;
              always @(posedge clk) rst_tri_en_hi <= rst_tri_en;
              always @(negedge clk) rst_tri_en_lo <= rst_tri_en;
              wire rst_tri_en_lat = clk ? rst_tri_en_hi : rst_tri_en_lo;
            SV
            # Tag writes and valid CAM operations are mutually exclusive.
            # Include the tag array in the asynchronous lookup dependencies.
            lines[828..829] = ["always @*\n", "\n"]
            @event_controls << { 'file' => file, 'lines' => [375, 378],
                                 'reason' => 'Hold the CAM inhibit sampled at each clock transition' }
            @event_controls << { 'file' => file, 'lines' => [829, 830],
                                 'reason' => 'Include tte_tag_ram2 in the asynchronous CAM lookup' }
          end

          def omit_delays(file, text, sites, reason)
            lines = text.lines
            changes = sites.map do |line, before|
              after = before.sub(/#\d+ /, '')
              unless lines.fetch(line - 1).sub!(before, after)
                raise ArgumentError, "Missing SPARC64 propagation delay at #{file}:#{line}"
              end
              { 'file' => file, 'line' => line, 'before' => before, 'after' => after, 'reason' => reason }
            end
            normalized = lines.join
            hashes = { 'source_sha256' => REVIEWED.fetch(file), 'staged_sha256' => Digest::SHA256.hexdigest(normalized) }
            @cycle_delays.concat(changes.map { |change| change.merge(hashes) })
            normalized
          end
        end
      end
    end
  end
end
