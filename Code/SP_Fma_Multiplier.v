module SP_Fma_Multiplier (
    input           clk,
    input           rst_n,
    input           start,
    input [31:0]    operand_a,
    input [31:0]    operand_b,
    
    output reg [47:0]       prod_mant,
    output reg signed [12:0] prod_exp,
    output reg              prod_sign,
    output reg              prod_is_nan,
    output reg              prod_is_inf,
    output reg              prod_is_zero,
    output reg              prod_is_invalid,
    output reg              done
);
    wire sign_a, sign_b;
    wire [7:0] exp_a, exp_b;
    wire [23:0] mant_a, mant_b;
    wire a_zero, a_inf, a_nan, a_denorm;
    wire b_zero, b_inf, b_nan, b_denorm;
    
    SP_Decoder dec_a(.fp_in(operand_a), .sign_out(sign_a), .exponent_out(exp_a), .mantissa_out(mant_a), .is_zero(a_zero), .is_infinity(a_inf), .is_nan(a_nan), .is_denormal(a_denorm));
    SP_Decoder dec_b(.fp_in(operand_b), .sign_out(sign_b), .exponent_out(exp_b), .mantissa_out(mant_b), .is_zero(b_zero), .is_infinity(b_inf), .is_nan(b_nan), .is_denormal(b_denorm));

    wire signed [12:0] true_exp_a = a_zero ? 13'sd0 : (a_denorm ? 13'sd1 : $signed({5'b0, exp_a}));
    wire signed [12:0] true_exp_b = b_zero ? 13'sd0 : (b_denorm ? 13'sd1 : $signed({5'b0, exp_b}));

    reg [2:0] state;
    reg [23:0] mant_a_mul, mant_b_mul;
    reg signed [12:0] exp_diff;
    wire [47:0] mul_tmp = mant_a_mul * mant_b_mul;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state <= 0; done <= 0;
            prod_is_nan <= 0; prod_is_inf <= 0; prod_is_zero <= 0; prod_is_invalid <= 0;
        end else begin
            case (state)
                0: begin // WAITING
                    done <= 0;
                    if (start) begin
                        prod_is_nan <= 0; prod_is_inf <= 0; prod_is_zero <= 0; prod_is_invalid <= 0;
                        state <= 1;
                    end
                end
                1: begin // SPECIAL_VAL
                    prod_sign <= sign_a ^ sign_b;
                    if ((a_nan && !mant_a[22]) || (b_nan && !mant_b[22]) || (a_zero && b_inf) || (a_inf && b_zero)) begin
                        prod_is_invalid <= 1; prod_is_nan <= 1; done <= 1; state <= 0;
                    end else if (a_nan || b_nan) begin
                        prod_is_nan <= 1; done <= 1; state <= 0;
                    end else if (a_zero || b_zero) begin
                        prod_is_zero <= 1; done <= 1; state <= 0;
                    end else if (a_inf || b_inf) begin
                        prod_is_inf <= 1; done <= 1; state <= 0;
                    end else begin
                        exp_diff <= true_exp_a + true_exp_b - 13'sd127;
                        mant_a_mul <= mant_a;
                        mant_b_mul <= mant_b;
                        state <= 2;
                    end
                end
                2: begin // NORMALIZE DENORMALS
                    if (!mant_a_mul[23]) begin
                        exp_diff <= exp_diff - 1; mant_a_mul <= mant_a_mul << 1;
                    end else if (!mant_b_mul[23]) begin
                        exp_diff <= exp_diff - 1; mant_b_mul <= mant_b_mul << 1;
                    end else begin
                        state <= 3;
                    end
                end
                3: begin // CALC PRODUCT
                    if (mul_tmp[47] == 1'b1) begin
                        prod_mant <= mul_tmp;       
                        prod_exp <= exp_diff + 1;
                    end else begin
                        prod_mant <= mul_tmp << 1;  
                        prod_exp <= exp_diff;
                    end
                    done <= 1; state <= 0;
                end
            endcase
        end
    end
endmodule