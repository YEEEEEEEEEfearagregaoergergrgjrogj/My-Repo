module SP_Fma_Adder (
    input           clk,
    input           rst_n,
    input           start,
    input [31:0]    operand_c,
    input           is_subtraction,
    input           is_negative,
    input [2:0]     rounding_mode,
    
    input [47:0]    prod_mant,
    input signed [12:0] prod_exp,
    input           prod_sign,
    input           prod_is_nan,
    input           prod_is_inf,
    input           prod_is_zero,
    input           prod_is_invalid,
    
    output [31:0]   result,
    output reg      flag_invalid,
    output reg      flag_overflow,
    output reg      flag_underflow,
    output reg      flag_inexact,
    output reg      done
);
    wire sign_c;
    wire [7:0] exp_c;
    wire [23:0] mant_c;
    wire c_zero, c_inf, c_nan, c_denorm;
    wire c_snan = c_nan && !operand_c[22];
    
    SP_Decoder dec_c (.fp_in(operand_c), .sign_out(sign_c), .exponent_out(exp_c), .mantissa_out(mant_c), .is_zero(c_zero), .is_infinity(c_inf), .is_nan(c_nan), .is_denormal(c_denorm));
    
    reg result_sign;
    reg [7:0] result_exp;
    reg [23:0] result_mant;
    SP_Encoder encoder (.sign_in(result_sign), .exponent_in(result_exp), .mantissa_in(result_mant), .fp_out(result));

    wire eff_prod_sign = prod_sign ^ is_negative;
    wire eff_sign_c = sign_c ^ is_subtraction;
    wire eff_sub = (eff_prod_sign != eff_sign_c);

    reg [2:0] state;
    localparam WAITING=0, SPECIAL_VAL=1, NORM_C=2, ALIGN=3, ADD=4, NORMALIZE=5, ROUND=6, PACK=7;

    reg [23:0] mant_c_norm;
    reg signed [12:0] true_exp_c;
    reg [47:0] mant_c_48;
    
    reg [50:0] mant_larger, mant_to_shift;
    reg [12:0] shift_amt;
    reg [51:0] mant_sum_52;
    reg signed [13:0] final_exp;
    reg s_bit_reg, round_up;

    wire [24:0] rounded_mant=mant_sum_52[50:27] + round_up;
    reg        round_up_unbounded;
    always@(*)begin
        case (rounding_mode)
            3'b000: round_up_unbounded = mant_sum_52[25];
            3'b001: round_up_unbounded = 0;
            3'b010: round_up_unbounded = (mant_sum_52[25] | mant_sum_52[24] | (|mant_sum_52[23:0]) | s_bit_reg) & result_sign;
            3'b011: round_up_unbounded = (mant_sum_52[25] | mant_sum_52[24] | (|mant_sum_52[23:0]) | s_bit_reg) & ~result_sign;
            3'b100: round_up_unbounded = mant_sum_52[25];
            default: round_up_unbounded = 0;
        endcase
    end
    wire        is_tiny_after_round=(final_exp == 14'd1) && !mant_sum_52[50] && ((mant_sum_52[49:26] != 24'hffffff) || !round_up_unbounded);

    reg s_bit_calc;
    integer k;
    always @(*) begin
        s_bit_calc = 0;
        if (shift_amt > 55) s_bit_calc = |mant_to_shift;
        else for (k=0; k<51; k=k+1) if (k < shift_amt && mant_to_shift[k]) s_bit_calc = 1;
    end

    wire [50:0] mant_shifted = (shift_amt > 55) ? 51'd0 : (mant_to_shift >> shift_amt);

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state <= WAITING; done <= 0;
            flag_invalid <= 0; flag_overflow <= 0; flag_underflow <= 0; flag_inexact <= 0;
        end else begin
            case (state)
                WAITING: begin
                    done <= 0;
                    if (start) begin
                        flag_invalid <= 0; flag_overflow <= 0; flag_underflow <= 0; flag_inexact <= 0;
                        true_exp_c <= c_zero ? 13'sd0 : (c_denorm ? 13'sd1 : $signed({5'b0, exp_c}));
                        mant_c_norm <= mant_c;
                        state <= SPECIAL_VAL;
                    end
                end

                SPECIAL_VAL: begin
                    if (prod_is_invalid || c_snan) begin
                        flag_invalid <= 1; result_sign <= 0; result_exp <= 8'hFF; result_mant <= {2'b11, 22'd0}; done <= 1; state <= WAITING;//SNAN => 7fc00000
                    end else if (prod_is_nan || c_nan) begin
                        result_sign <= 0; result_exp <= 8'hFF; result_mant <= {2'b11, 22'd0}; done <= 1; state <= WAITING;
                    end else if (prod_is_inf && c_inf) begin
                        if (eff_prod_sign != eff_sign_c) begin
                            flag_invalid <= 1; result_sign <= 0; result_exp <= 8'hFF; result_mant <= {2'b11, 22'd0};
                        end else begin
                            result_sign <= eff_prod_sign; result_exp <= 8'hFF; result_mant <= 24'd0;//無窮大
                        end
                        done <= 1; state <= WAITING;
                    end else if (prod_is_inf) begin
                        result_sign <= eff_prod_sign; result_exp <= 8'hFF; result_mant <= 24'd0; done <= 1; state <= WAITING;
                    end else if (c_inf) begin
                        result_sign <= eff_sign_c; result_exp <= 8'hFF; result_mant <= 24'd0; done <= 1; state <= WAITING;
                    end else if (prod_is_zero && c_zero) begin
                        result_sign <= (eff_prod_sign == eff_sign_c) ? eff_prod_sign : (rounding_mode == 3'b010);
                        result_exp <= 0; result_mant <= 0; done <= 1; state <= WAITING;
                    end else if (c_denorm) begin
                        state <= NORM_C;
                    end else begin//normal  
                        mant_c_48 <= {mant_c, 24'd0};
                        state <= ALIGN;
                    end
                end

                NORM_C: begin
                    if (!mant_c_norm[23]) begin
                        true_exp_c <= true_exp_c - 1; mant_c_norm <= mant_c_norm << 1;
                    end else begin
                        mant_c_48 <= {mant_c_norm, 24'd0}; state <= ALIGN;
                    end
                end

                ALIGN: begin
                    if (prod_is_zero) begin
                        result_sign <= eff_sign_c; mant_sum_52 <= {1'b0, mant_c_48, 3'b000}; final_exp <= true_exp_c; s_bit_reg <= 0; state <= NORMALIZE;
                    end else if (c_zero) begin
                        result_sign <= eff_prod_sign; mant_sum_52 <= {1'b0, prod_mant, 3'b000}; final_exp <= prod_exp; s_bit_reg <= 0; state <= NORMALIZE;
                    end else begin
                        if (prod_exp > true_exp_c || (prod_exp == true_exp_c && prod_mant >= mant_c_48)) begin
                            result_sign <= eff_prod_sign; final_exp <= prod_exp;
                            mant_larger <= {prod_mant, 3'b000}; mant_to_shift <= {mant_c_48, 3'b000}; shift_amt <= prod_exp - true_exp_c;
                        end else begin
                            result_sign <= eff_sign_c; final_exp <= true_exp_c;
                            mant_larger <= {mant_c_48, 3'b000}; mant_to_shift <= {prod_mant, 3'b000}; shift_amt <= true_exp_c - prod_exp;
                        end
                        state <= ADD;
                    end
                end

                ADD: begin
                    if (eff_sub) mant_sum_52 <= mant_larger - mant_shifted - s_bit_calc;
                    else mant_sum_52 <= mant_larger + mant_shifted;
                    s_bit_reg <= s_bit_calc;
                    state <= NORMALIZE;
                end

                NORMALIZE: begin
                    if (mant_sum_52 == 0) begin
                        
                        if (s_bit_reg == 0) begin 
                            result_sign <= (rounding_mode == 3'b010) ? 1'b1 : 1'b0; 
                        end
                        
                        final_exp <= 1; 
                        state <= ROUND;
                    end else if ($signed(final_exp) < 1) begin
                        mant_sum_52 <= mant_sum_52 >> 1; s_bit_reg <= s_bit_reg | mant_sum_52[0]; final_exp <= final_exp + 1;//normal的次方為1~254
                    end else if (mant_sum_52[51] == 1) begin
                        mant_sum_52 <= mant_sum_52 >> 1; s_bit_reg <= s_bit_reg | mant_sum_52[0]; final_exp <= final_exp + 1;
                    end else if (mant_sum_52[50] == 0 && final_exp > 1) begin
                        mant_sum_52 <= mant_sum_52 << 1; final_exp <= final_exp - 1; 
                    end else begin
                        state <= ROUND;
                    end
                end

                ROUND: begin
                    flag_inexact <= mant_sum_52[26] | mant_sum_52[25] | (|mant_sum_52[24:0]) | s_bit_reg;
                    case (rounding_mode)
                        3'b000: round_up <= mant_sum_52[26] & (mant_sum_52[27] | mant_sum_52[25] | (|mant_sum_52[24:0]) | s_bit_reg);
                        3'b001: round_up <= 0;
                        3'b010: round_up <= (mant_sum_52[26] | mant_sum_52[25] | (|mant_sum_52[24:0]) | s_bit_reg) & result_sign;
                        3'b011: round_up <= (mant_sum_52[26] | mant_sum_52[25] | (|mant_sum_52[24:0]) | s_bit_reg) & ~result_sign;
                        3'b100: round_up <= mant_sum_52[26];
                        default: round_up <= 0;
                    endcase
                    state <= PACK;
                end

                PACK: begin
                    
                    if((rounded_mant[24] && (final_exp >= 14'sd254)) || (!rounded_mant[24] && (final_exp >= 14'sd255)) )begin
                        flag_overflow <= 1; 
                        flag_inexact <= 1;
                        if((rounding_mode==3'b001) || ((rounding_mode==3'b010) && !result_sign) || ((rounding_mode==3'b011) && result_sign))begin
                            result_exp <= 8'hFE;
                            result_mant <= 24'hffffff;
                        end
                        else begin
                            result_exp <= 8'hFF;
                            result_mant <= 0;
                        end
                    end
                    else if (rounded_mant == 0) begin
                        
                        result_exp <= 0; result_mant <= 0;
                        if (flag_inexact) flag_underflow <= 1; 
                    end 
                    else if (rounded_mant[24]) begin // Rounding 
                            result_exp <= final_exp + 1; result_mant <= rounded_mant[24:1];
                    end else begin

                            
                            if (final_exp == 14'sd1 && rounded_mant[23] == 0) begin
                                result_exp <= 0; // Subnormal 
                                if (flag_inexact) flag_underflow <= 1;
                            end else begin
                                result_exp <= final_exp[7:0]; 
                                if (flag_inexact && is_tiny_after_round) flag_underflow <= 1;
                            end
                            result_mant <= rounded_mant[23:0];
                        
                    end
                    done <= 1; state <= WAITING;
                end
            endcase
        end
    end
endmodule