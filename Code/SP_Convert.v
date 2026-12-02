
module SP_Convert (
    input               clk,
    input               rst_n,
    input               start,
    input [31:0]        operand_in,
    input [1:0]         input_type,
    input [1:0]         output_type,
    input [2:0]         rounding_mode,
    output reg [31:0]   result,
    output reg          flag_invalid,
    output reg          flag_overflow,
    output reg          flag_underflow,
    output reg          flag_inexact,
    output reg          done
);
    // --- Type & Constant Definitions ---
    localparam FP_TYPE_FP32 = 2'b00, FP_TYPE_FP64 = 2'b01;
    localparam FP_TYPE_INT32 = 2'b10, FP_TYPE_UINT32 = 2'b11;
    localparam INT32_MAX_VAL = 64'h000000007FFFFFFF;
    localparam INT32_MIN_VAL = 64'h0000000080000000;
    localparam UINT32_MAX_VAL = 64'h00000000FFFFFFFF;
    localparam UINT32_MIN_VAL = 64'h0000000000000000;

    localparam RNE = 3'b000;
    localparam RTZ = 3'b001;
    localparam RDN = 3'b010;
    localparam RUP = 3'b011;
    localparam RMM = 3'b100;

    // --- Decode / Unpack ---
    wire sign_a_dec;
    wire [7:0] exp_a_dec;
    wire [23:0] mant_a_dec;
    wire is_a_zero, is_a_infinity, is_a_nan, is_a_denormal;

    SP_Decoder decoder_a (
        .fp_in(operand_in), 
        .sign_out(sign_a_dec), 
        .exponent_out(exp_a_dec), 
        .mantissa_out(mant_a_dec), 
        .is_zero(is_a_zero), 
        .is_infinity(is_a_infinity), 
        .is_nan(is_a_nan), 
        .is_denormal(is_a_denormal) 
    );

    // ==========================================
    // Priority Encoder Function for Stage 1
    // ==========================================
    function [4:0] find_leading_zero_32;
        input [31:0] val;
        begin
            if (val[31]) find_leading_zero_32 = 5'd0;
            else if (val[30]) find_leading_zero_32 = 5'd1;
            else if (val[29]) find_leading_zero_32 = 5'd2;
            else if (val[28]) find_leading_zero_32 = 5'd3;
            else if (val[27]) find_leading_zero_32 = 5'd4;
            else if (val[26]) find_leading_zero_32 = 5'd5;
            else if (val[25]) find_leading_zero_32 = 5'd6;
            else if (val[24]) find_leading_zero_32 = 5'd7;
            else if (val[23]) find_leading_zero_32 = 5'd8;
            else if (val[22]) find_leading_zero_32 = 5'd9;
            else if (val[21]) find_leading_zero_32 = 5'd10;
            else if (val[20]) find_leading_zero_32 = 5'd11;
            else if (val[19]) find_leading_zero_32 = 5'd12;
            else if (val[18]) find_leading_zero_32 = 5'd13;
            else if (val[17]) find_leading_zero_32 = 5'd14;
            else if (val[16]) find_leading_zero_32 = 5'd15;
            else if (val[15]) find_leading_zero_32 = 5'd16;
            else if (val[14]) find_leading_zero_32 = 5'd17;
            else if (val[13]) find_leading_zero_32 = 5'd18;
            else if (val[12]) find_leading_zero_32 = 5'd19;
            else if (val[11]) find_leading_zero_32 = 5'd20;
            else if (val[10]) find_leading_zero_32 = 5'd21;
            else if (val[9])  find_leading_zero_32 = 5'd22;
            else if (val[8])  find_leading_zero_32 = 5'd23;
            else if (val[7])  find_leading_zero_32 = 5'd24;
            else if (val[6])  find_leading_zero_32 = 5'd25;
            else if (val[5])  find_leading_zero_32 = 5'd26;
            else if (val[4])  find_leading_zero_32 = 5'd27;
            else if (val[3])  find_leading_zero_32 = 5'd28;
            else if (val[2])  find_leading_zero_32 = 5'd29;
            else if (val[1])  find_leading_zero_32 = 5'd30;
            else if (val[0])  find_leading_zero_32 = 5'd31;
            else              find_leading_zero_32 = 5'd31; // fallback
        end
    endfunction

    // ==========================================
    // Pipeline Stage 1: Preparation & Decode
    // ==========================================
    reg s1_normal_path_enable;
    reg s1_flag_invalid;
    reg [63:0] s1_special_result_int;
    reg s1_is_shift_right;
    reg [5:0] s1_shift_amt; // Max shift is around 31
    reg [31:0] s1_abs_int_val;
    reg s1_final_sign;
    
    // Pass-through control signals
    reg [1:0] s1_input_type;
    reg [1:0] s1_output_type;
    reg [2:0] s1_rounding_mode;
    
    // Pass-through FP components
    reg s1_sign_a_dec;
    reg [7:0] s1_exp_a_dec;
    reg [23:0] s1_mant_a_dec;
    reg s1_valid;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_normal_path_enable <= 0;
            s1_flag_invalid <= 0;
            s1_special_result_int <= 0;
            s1_is_shift_right <= 0;
            s1_shift_amt <= 0;
            s1_abs_int_val <= 0;
            s1_final_sign <= 0;
            
            s1_input_type <= 0;
            s1_output_type <= 0;
            s1_rounding_mode <= 0;
            s1_sign_a_dec <= 0;
            s1_exp_a_dec <= 0;
            s1_mant_a_dec <= 0;
            s1_valid <= 0;
        end else begin
            s1_valid <= start;
            if (start) begin
                s1_input_type <= input_type;
                s1_output_type <= output_type;
                s1_rounding_mode <= rounding_mode;
                s1_sign_a_dec <= sign_a_dec;
                s1_exp_a_dec <= exp_a_dec;
                s1_mant_a_dec <= mant_a_dec;
                
                s1_flag_invalid <= 0;
                s1_normal_path_enable <= 1;
                s1_special_result_int <= 0;
                s1_shift_amt <= 0;
                s1_is_shift_right <= 0;
                s1_final_sign <= 0;
                s1_abs_int_val <= 0;

                // 1. Special Value Handling (FP to Int)
                if (input_type == FP_TYPE_FP32) begin
                    if (is_a_nan) begin
                        s1_normal_path_enable <= 0;
                        s1_flag_invalid <= 1;
                        if (output_type == FP_TYPE_INT32) s1_special_result_int <= INT32_MIN_VAL - 1;
                        else if (output_type == FP_TYPE_UINT32) s1_special_result_int <= UINT32_MAX_VAL;
                    end else if (is_a_infinity) begin
                        s1_normal_path_enable <= 0;
                        s1_flag_invalid <= 1;
                        if (output_type == FP_TYPE_INT32) s1_special_result_int <= sign_a_dec ? INT32_MIN_VAL : INT32_MAX_VAL;
                        else if (output_type == FP_TYPE_UINT32) s1_special_result_int <= sign_a_dec ? UINT32_MIN_VAL : UINT32_MAX_VAL;
                    end else if (is_a_zero) begin
                        s1_normal_path_enable <= 0;
                        s1_special_result_int <= 0;
                    end else begin
                        // Calculate shift amount for FP to Int conversion
                        // Shift = 150 - exp. If exp > 150, shift is negative (shift left).
                        if (exp_a_dec >= 127) begin
                            if ({24'b0, exp_a_dec} <= 150) begin
                                s1_is_shift_right <= 1;
                                s1_shift_amt <= 150 - exp_a_dec;
                            end else begin
                                s1_is_shift_right <= 0;
                                s1_shift_amt <= exp_a_dec - 150;
                            end
                        end
                    end
                end else begin 
                    // Int to FP
                    if (operand_in == 0) begin
                        s1_normal_path_enable <= 0;
                        s1_special_result_int <= 0;
                    end else begin
                        s1_final_sign <= (input_type == FP_TYPE_INT32) & operand_in[31];
                        s1_abs_int_val <= ((input_type == FP_TYPE_INT32) & operand_in[31]) ? -operand_in : operand_in;
                    end
                end
            end
        end
    end

    // ==========================================
    // Pipeline Stage 2: Shifter & Exponent Calc
    // ==========================================
    reg s2_normal_path_enable;
    reg s2_flag_invalid;
    reg [63:0] s2_result_int;
    reg [63:0] s2_shifted_val; // Remainder bits for rounding
    reg [7:0] s2_final_exp;
    reg s2_final_sign;
    
    // Pass-through
    reg [1:0] s2_input_type;
    reg [1:0] s2_output_type;
    reg [2:0] s2_rounding_mode;
    reg s2_sign_a_dec;
    reg [7:0] s2_exp_a_dec;
    reg [23:0] s2_mant_a_dec;
    reg s2_valid;

    reg [4:0] lz_count;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_normal_path_enable <= 0;
            s2_flag_invalid <= 0;
            s2_result_int <= 0;
            s2_shifted_val <= 0;
            s2_final_exp <= 0;
            s2_final_sign <= 0;
            
            s2_input_type <= 0;
            s2_output_type <= 0;
            s2_rounding_mode <= 0;
            s2_sign_a_dec <= 0;
            s2_exp_a_dec <= 0;
            s2_mant_a_dec <= 0;
            s2_valid <= 0;
        end else begin
            s2_valid <= s1_valid;
            
            s2_input_type <= s1_input_type;
            s2_output_type <= s1_output_type;
            s2_rounding_mode <= s1_rounding_mode;
            s2_sign_a_dec <= s1_sign_a_dec;
            s2_exp_a_dec <= s1_exp_a_dec;
            s2_mant_a_dec <= s1_mant_a_dec;
            
            s2_normal_path_enable <= s1_normal_path_enable;
            s2_flag_invalid <= s1_flag_invalid;
            s2_result_int <= s1_special_result_int;
            s2_shifted_val <= 0;
            s2_final_exp <= 0;
            s2_final_sign <= s1_final_sign;

            if (s1_valid && s1_normal_path_enable) begin
                if (s1_input_type == FP_TYPE_FP32) begin
                    // FP to INT/UINT
                    if (s1_output_type == FP_TYPE_UINT32) begin
                        if (s1_exp_a_dec < 127) begin
                            s2_result_int <= 0; 
                        end else if (s1_sign_a_dec) begin
                            s2_flag_invalid <= 1;
                            s2_result_int <= 0;
                        end else if (s1_exp_a_dec > 158) begin
                            s2_flag_invalid <= 1;
                            s2_result_int <= UINT32_MAX_VAL;
                        end else begin
                            if (s1_is_shift_right) begin
                                s2_result_int <= {40'b0, s1_mant_a_dec} >> s1_shift_amt;
                                s2_shifted_val <= {40'b0, s1_mant_a_dec} << (24 - s1_shift_amt);
                            end else begin
                                s2_result_int <= {40'b0, s1_mant_a_dec} << s1_shift_amt;
                                s2_shifted_val <= 0; // No bits lost on left shift
                            end
                        end
                    end 
                    else if (s1_output_type == FP_TYPE_INT32) begin
                        if (s1_exp_a_dec < 127) begin
                            s2_result_int <= 0;
                        end else if (s1_exp_a_dec >= 158) begin
                            if (s1_sign_a_dec && (s1_exp_a_dec == 158) && (s1_mant_a_dec == {1'b1, 23'b0})) begin
                                s2_result_int <= INT32_MIN_VAL;
                            end else begin
                                s2_flag_invalid <= 1;
                                s2_result_int <= s1_sign_a_dec ? INT32_MIN_VAL : INT32_MAX_VAL;
                            end
                        end else begin
                            if (s1_is_shift_right) begin
                                s2_result_int <= {40'b0, s1_mant_a_dec} >> s1_shift_amt;
                                s2_shifted_val <= {40'b0, s1_mant_a_dec} << (24 - s1_shift_amt);
                            end else begin
                                s2_result_int <= {40'b0, s1_mant_a_dec} << s1_shift_amt;
                                s2_shifted_val <= 0;
                            end
                        end
                    end
                end else begin
                    // INT/UINT to FP
                    lz_count = find_leading_zero_32(s1_abs_int_val);
                    s2_final_exp <= 8'd158 - lz_count;
                    // Move the MSB to bit 62 of result_int (which corresponds to normal alignment)
                    // We need to shift left by (31 - lz_count) so MSB is at pos 62? 
                    // Actually, operand_in is max 32 bits. We want it at bit 62.
                    // So we shift left by (31 - lz_count). 
                    // Wait, if we just shift by lz_count, MSB hits bit 31.
                    // Let's just follow the old logic structure but do it in one shot:
                    // result_int_comb was: {1'b0, operand_in, 31'b0} then shifted left.
                    // So shift amount is lz_count.
                    s2_result_int <= {1'b0, s1_abs_int_val, 31'b0} << lz_count;
                end
            end
        end
    end

    // ==========================================
    // Pipeline Stage 3: Rounding & Pack (Combinational -> Latch)
    // ==========================================
    reg lsb, g_bit, r_bit, s_bit, round_up;
    reg [63:0] final_result_int;
    reg        final_flag_invalid;
    reg        final_flag_inexact;
    reg [23:0] final_mant_stage3;
    reg [7:0]  final_exp_stage3;
    wire [31:0] result_sp_stage3;
    reg [31:0] final_result_comb;

    always @(*) begin
        // Default assignments
        final_result_int = s2_result_int;
        final_flag_invalid = s2_flag_invalid;
        final_flag_inexact = 0;
        round_up = 0;
        final_mant_stage3 = 0;
        final_exp_stage3 = s2_final_exp;
        lsb = 0; g_bit = 0; r_bit = 0; s_bit = 0;

        if (s2_normal_path_enable) begin
            // --- SP -> UINT Conversion (Rounding) ---
            if (s2_input_type == FP_TYPE_FP32 && s2_output_type == FP_TYPE_UINT32) begin
                if (s2_exp_a_dec < 127) begin
                    final_flag_inexact = |s2_mant_a_dec[23:0];
                    if (final_flag_inexact) begin
                         case (s2_rounding_mode)
                            3'b000: if (s2_exp_a_dec == 126 && s2_mant_a_dec[22:0] != 0) begin
                                        if (s2_sign_a_dec) begin final_flag_invalid = 1; final_flag_inexact = 0; end
                                        else final_result_int = 1;
                                    end
                            3'b010: if (s2_sign_a_dec) begin final_flag_invalid = 1; final_flag_inexact = 0; end
                            3'b011: if (!s2_sign_a_dec) final_result_int = 1;
                            3'b100: if (s2_exp_a_dec == 126) begin
                                        if (s2_sign_a_dec) begin final_flag_invalid = 1; final_flag_inexact = 0; end
                                        else final_result_int = 1;
                                    end
                        endcase
                    end
                end else if (!s2_flag_invalid) begin
                    lsb = s2_result_int[0];
                    g_bit = s2_shifted_val[23];
                    r_bit = s2_shifted_val[22];
                    s_bit = |s2_shifted_val[21:0];
                    final_flag_inexact = g_bit | r_bit | s_bit;
                    case (s2_rounding_mode)
                        3'b000: round_up = g_bit & (lsb | r_bit | s_bit); 
                        3'b011: round_up = final_flag_inexact; 
                        3'b100: round_up = final_flag_inexact; 
                    endcase
                    final_result_int = s2_result_int + {63'b0, round_up};
                    if (final_result_int[63:32] != 0) begin
                        final_flag_invalid = 1; final_flag_inexact = 0; final_result_int = UINT32_MAX_VAL;
                    end
                end
            end
            
            // --- SP -> INT Conversion (Rounding) ---
            else if (s2_input_type == FP_TYPE_FP32 && s2_output_type == FP_TYPE_INT32) begin
                 if (s2_exp_a_dec < 127) begin
                    final_flag_inexact = |s2_mant_a_dec[23:0];
                    if (final_flag_inexact) begin
                         case (s2_rounding_mode)
                            3'b000: if (s2_exp_a_dec == 126 && s2_mant_a_dec[22:0] != 0) 
                                        final_result_int = s2_sign_a_dec ? {32'b0, -$signed(32'd1)} : 64'd1;
                            3'b010: if (s2_sign_a_dec) final_result_int = {32'b0, -$signed(32'd1)};
                            3'b011: if (!s2_sign_a_dec) final_result_int = 64'd1;
                            3'b100: if (s2_exp_a_dec == 126) 
                                        final_result_int = s2_sign_a_dec ? {32'b0, -$signed(32'd1)} : 64'd1;
                        endcase
                    end
                end else if (!s2_flag_invalid) begin
                    lsb = s2_result_int[0];
                    g_bit = s2_shifted_val[23];
                    r_bit = s2_shifted_val[22];
                    s_bit = |s2_shifted_val[21:0];
                    final_flag_inexact = g_bit | r_bit | s_bit;
                    
                    case (s2_rounding_mode)
                        3'b000: round_up = g_bit & (lsb | r_bit | s_bit); 
                        3'b010: round_up = final_flag_inexact & s2_sign_a_dec; 
                        3'b011: round_up = final_flag_inexact & ~s2_sign_a_dec; 
                        3'b100: round_up = final_flag_inexact; 
                    endcase
                    
                    final_result_int = s2_result_int + {63'b0, round_up};
                    
                    if (final_result_int[31:0] == {1'b1, 31'b0}) begin
                        if (s2_sign_a_dec) final_result_int = INT32_MIN_VAL; 
                        else begin final_flag_invalid = 1; final_flag_inexact = 0; final_result_int = INT32_MAX_VAL; end
                    end else if (s2_sign_a_dec) begin
                        final_result_int = {32'b0, -$signed(final_result_int[31:0])};
                    end
                end
            end
            
            // --- INT/UINT -> SP Conversion (Rounding) ---
            else begin
                lsb = s2_result_int[39];
                g_bit = s2_result_int[38];
                r_bit = s2_result_int[37];
                s_bit = |s2_result_int[36:0];
                final_flag_inexact = g_bit | r_bit | s_bit;
                case (s2_rounding_mode)
                    3'b000: round_up = g_bit & (lsb | r_bit | s_bit); 
                    3'b010: round_up = final_flag_inexact & s2_final_sign; 
                    3'b011: round_up = final_flag_inexact & ~s2_final_sign;
                    3'b100: round_up = final_flag_inexact; 
                endcase
                
                final_result_int = s2_result_int;
                if (round_up) final_result_int = final_result_int + {24'b0, 1'b1, 39'b0}; 
                
                if (final_result_int[63]) begin 
                    final_result_int = final_result_int >> 1; 
                    final_exp_stage3 = final_exp_stage3 + 1; 
                end
                
                final_mant_stage3 = final_result_int[62:39];
            end
        end 
        
        final_result_comb = (s2_output_type == FP_TYPE_FP32) ? result_sp_stage3 : final_result_int[31:0];
    end

    SP_Encoder encoder_stage3 ( 
        .sign_in(s2_final_sign), 
        .exponent_in(final_exp_stage3), 
        .mantissa_in(final_mant_stage3), 
        .fp_out(result_sp_stage3) 
    );

    // ==========================================
    // Stage 3 Output Latch
    // ==========================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result <= 0;
            flag_invalid <= 0;
            flag_overflow <= 0;
            flag_underflow <= 0;
            flag_inexact <= 0;
            done <= 0;
        end else begin
            done <= s2_valid;
            if (s2_valid) begin
                result <= final_result_comb;
                flag_invalid <= final_flag_invalid;
                flag_inexact <= final_flag_inexact;
                flag_overflow <= 0;
                flag_underflow <= 0;
            end
        end
    end
endmodule