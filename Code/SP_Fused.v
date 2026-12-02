module SP_Fused (
    input               clk,
    input               rst_n,
    input               start,
    input [31:0]        operand_a,
    input [31:0]        operand_b,
    input [31:0]        operand_c,
    input               is_subtraction,
    input               is_negative,
    input [2:0]         rounding_mode,
    output [31:0]       result,
    output              flag_invalid,
    output              flag_overflow,
    output              flag_underflow,
    output              flag_inexact,
    output              done
);
 
    wire [47:0] prod_mant;
    wire signed [12:0] prod_exp;
    wire prod_sign, prod_is_nan, prod_is_inf, prod_is_zero, prod_is_invalid;
    wire mult_done;

    SP_Fma_Multiplier multiplier (
        .clk(clk),
        .rst_n(rst_n),
        .start(start),
        .operand_a(operand_a),
        .operand_b(operand_b),
        .prod_mant(prod_mant),
        .prod_exp(prod_exp),
        .prod_sign(prod_sign),
        .prod_is_nan(prod_is_nan),
        .prod_is_inf(prod_is_inf),
        .prod_is_zero(prod_is_zero),
        .prod_is_invalid(prod_is_invalid),
        .done(mult_done)
    );

    SP_Fma_Adder adder (
        .clk(clk),
        .rst_n(rst_n),
        .start(mult_done), 
        .operand_c(operand_c),
        .is_subtraction(is_subtraction),
        .is_negative(is_negative),  
        .rounding_mode(rounding_mode),
        
        .prod_mant(prod_mant),
        .prod_exp(prod_exp),
        .prod_sign(prod_sign),
        .prod_is_nan(prod_is_nan),
        .prod_is_inf(prod_is_inf),
        .prod_is_zero(prod_is_zero),
        .prod_is_invalid(prod_is_invalid),
        
        .result(result),
        .flag_invalid(flag_invalid),
        .flag_overflow(flag_overflow),
        .flag_underflow(flag_underflow),
        .flag_inexact(flag_inexact),
        .done(done)
    );

endmodule