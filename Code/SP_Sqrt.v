module SP_Sqrt (
    input           clk,
    input           rst_n,
    input               start,
    input [31:0]        operand_a,
    input [2:0]         rounding_mode,
    output reg [31:0]   result,
    output reg          flag_invalid,
    output reg          flag_inexact,
    output reg          done
);
    // operand a
    reg  [31:0] operand_a_reg;
    wire sign_a_dec;
    wire [7:0] exp_a_dec;
    wire [23:0] mant_a_dec;
    wire is_a_zero, is_a_infinity, is_a_nan, is_a_denormal;

    // Decode 
    SP_Decoder decoder_a ( 
        .fp_in(operand_a_reg), 
        .sign_out(sign_a_dec), 
        .exponent_out(exp_a_dec), 
        .mantissa_out(mant_a_dec), 
        .is_zero(is_a_zero), 
        .is_infinity(is_a_infinity), 
        .is_nan(is_a_nan), 
        .is_denormal(is_a_denormal) 
    );

    // State Machine
    reg [3:0] state;
    localparam  WAITING     = 4'd0,
                SPECIAL_VAL = 4'd1,
                NORMALIZE   = 4'd2,
                CALC_EXP    = 4'd3,
                MANT_SQRT   = 4'd4,
                ROUNDING    = 4'd5,
                READY_CALC  = 4'd6,
                READY       = 4'd7;

    // Internal Registers for Restoring Sqrt
    reg signed [9:0] true_exp;
    reg [23:0] mant_a_reg;
    reg [51:0] D; // Radicand Register
    reg [29:0] R; // Remainder
    reg [25:0] Q; // Quotient (Root)
    reg [4:0]  count;
    
    reg sticky;
    reg [7:0] final_exp;
    reg final_sign;
    reg round_up;

    // Combinational logic for shifting and testing (Restoring step)
    wire [29:0] R_temp = {R[27:0], D[51:50]};//4R+Next 2 bits D
    wire [29:0] Test   = {2'b00, Q, 2'b01};//4Q+1

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state <= WAITING;
            done <= 0;
            result <= 0;
            flag_invalid <= 0;
            flag_inexact <= 0;
        end else begin
            case (state)
                WAITING: begin
                    flag_invalid <= 0;
                    flag_inexact <= 0;
                    done <= 0;
                    if (start) begin
                        operand_a_reg <= operand_a;
                        state <= SPECIAL_VAL;
                    end
                end

                SPECIAL_VAL: begin
                    final_sign <= 1'b0; // Square root result is always positive

                    if (is_a_nan) begin
                        flag_invalid <= ~mant_a_dec[22]; // sNaN raises invalid flag。mant_a_dec[22]=0 is snan ;mant_a_dec[22]=1 is qnan
                        result <= 32'h7fc00000;
                        state <= READY;
                    end else if (sign_a_dec && !is_a_zero) begin
                        flag_invalid <= 1;      // Negative non-zero raises invalid
                        result <= 32'h7fc00000; // NaN
                        state <= READY;
                    end else if (is_a_zero) begin
                        result <= {sign_a_dec, 31'b0}; // Preserves -0 and +0
                        state <= READY;
                    end else if (is_a_infinity) begin
                        result <= 32'h7f800000; // +Inf
                        state <= READY;
                    end else begin
                        // Normal or Subnormal preprocessing
                        true_exp <= is_a_denormal ? -10'sd126 : ($signed({2'b00, exp_a_dec}) - 10'sd127);
                        mant_a_reg <= mant_a_dec;
                        state <= NORMALIZE;
                    end
                end

                NORMALIZE: begin
                    // Subnormal handling: Left shift until MSB is 1
                    if (!mant_a_reg[23]) begin
                        mant_a_reg <= mant_a_reg << 1;
                        true_exp <= true_exp - 1;
                    end else begin
                        state <= CALC_EXP;
                    end
                end

                CALC_EXP: begin
                    // Exponent logic: Parity determines if we shift the Radicand left by 1
                    if (true_exp[0]) begin // Odd exponent 
                        D <= {mant_a_reg, 1'b0, 27'b0}; 
                    end else begin         // Even exponent 
                        D <= {1'b0, mant_a_reg, 27'b0};
                    end
                    
                    R <= 0;
                    Q <= 0;
                    count <= 0;
                    
                    // Root Exponent = (True Exp >> 1) + 127
                    final_exp <= ($signed(true_exp) >>> 1) + 127;
                    state <= MANT_SQRT;
                end

                MANT_SQRT: begin
                    // Digit-by-Digit Root Calculation (runs 26 iterations)
                    if (count < 26) begin
                        if (R_temp >= Test) begin
                            R <= R_temp - Test;
                            Q <= {Q[24:0], 1'b1};//2Q+1
                        end else begin
                            R <= R_temp;
                            Q <= {Q[24:0], 1'b0};//2Q
                        end
                        D <= {D[49:0], 2'b00};
                        count <= count + 1;
                    end else begin
                        // After 26 bits are formed, anything left in the remainder is the Sticky Bit
                        sticky <= (R != 0) | (D != 0); 
                        state <= ROUNDING;
                    end
                end

                ROUNDING: begin
                    
                    flag_inexact <= Q[1] | Q[0] | sticky;

                    case (rounding_mode)
                        3'b000: round_up <= Q[1] & (Q[2] | Q[0] | sticky);  // RNE
                        3'b001: round_up <= 1'b0;                           // RTZ
                        3'b010: round_up <= (Q[1] | Q[0] | sticky) & final_sign;  // RDN
                        3'b011: round_up <= (Q[1] | Q[0] | sticky) & ~final_sign; // RUP
                        3'b100: round_up <= Q[1] ;         // RMM
                        default: round_up <= 1'b0;
                    endcase
                    state <= READY_CALC;
                end

                READY_CALC: begin
                    if (round_up) begin
                        
                        if (Q[25:2] == 24'hffffff) begin
                            result <= {final_sign, final_exp + 8'd1, 23'd0};
                        end else begin
                            result <= {final_sign, final_exp, Q[24:2] + 23'd1};
                        end
                    end else begin
                        result <= {final_sign, final_exp, Q[24:2]};
                    end
                    state <= READY;
                end

                READY: begin
                    done <= 1;
                    state <= WAITING;
                end

                default: begin
                    done <= 1;
                    state <= WAITING;
                end
            endcase
        end
    end

endmodule