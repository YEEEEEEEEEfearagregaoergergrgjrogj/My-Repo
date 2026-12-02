module SP_Min_Max (
    input           clk,
    input           rst_n,
    input                   start,
    input [31:0]            operand_a,
    input [31:0]            operand_b,
    input [2:0]             func3,
    output reg [31:0]       result,
    output reg              flag_invalid,
    output                  done
);
    // operand a
    wire sign_a_dec;
    wire [7:0] exp_a_dec;
    wire [23:0] mant_a_dec;
    wire is_a_zero, is_a_infinity, is_a_nan, is_a_denormal;

    // operand b
    wire sign_b_dec;
    wire [7:0] exp_b_dec;
    wire [23:0] mant_b_dec;
    wire is_b_zero, is_b_infinity, is_b_nan, is_b_denormal;

    // Decode / Encode
    SP_Decoder decoder_a ( .fp_in(operand_a), .sign_out(sign_a_dec), .exponent_out(exp_a_dec), .mantissa_out(mant_a_dec), .is_zero(is_a_zero), .is_infinity(is_a_infinity), .is_nan(is_a_nan), .is_denormal(is_a_denormal) );
    SP_Decoder decoder_b ( .fp_in(operand_b), .sign_out(sign_b_dec), .exponent_out(exp_b_dec), .mantissa_out(mant_b_dec), .is_zero(is_b_zero), .is_infinity(is_b_infinity), .is_nan(is_b_nan), .is_denormal(is_b_denormal) );

    // Local params
    localparam CMP_MAX = 3'b001;
    localparam CMP_MIN = 3'b000;

    // Local variables
    reg normal_path_enable;
    reg temp_eq, temp_gt, temp_lt, flag_eq, flag_gt, flag_lt;

    wire is_a_snan = is_a_nan & !mant_a_dec[22];
    wire is_b_snan = is_b_nan & !mant_b_dec[22];


    wire [31:0] a_mag = (operand_a[31]) ? ~operand_a : {1'b1, operand_a[30:0]};
    wire [31:0] b_mag = (operand_b[31]) ? ~operand_b : {1'b1, operand_b[30:0]};
    always @(*) begin
        // init
        result = 0;
        flag_invalid = 0;
        normal_path_enable = 1;
        
        flag_eq = (a_mag == b_mag);
        flag_gt = (a_mag > b_mag);
        flag_lt = (a_mag < b_mag);


        if (is_a_nan || is_b_nan) begin
            normal_path_enable = 1'b0;
            if (is_a_snan || is_b_snan) flag_invalid = 1'b1;
            
            if (is_a_nan && is_b_nan) result = 32'h7fc00000;
            else result = (is_a_nan) ? operand_b : operand_a;
        end
        

        if (normal_path_enable) begin
            case (func3)
                CMP_MAX: result = (flag_eq | flag_gt) ? operand_a : operand_b;
                CMP_MIN: result = (flag_eq | flag_lt) ? operand_a : operand_b;
                default: result = 32'b0; 
            endcase

        end
    end

    assign done = start;

endmodule
