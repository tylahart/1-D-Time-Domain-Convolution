-- Tyla Hart 84821468
-- James Woelke 53284133

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- reg entity
entity reg is
    generic(WIDTH : positive);
    port(
        clk    : in  std_logic;
        rst    : in  std_logic;
        en     : in  std_logic;
        input  : in  std_logic_vector(WIDTH-1 downto 0);
        output : out std_logic_vector(WIDTH-1 downto 0)
    );
end reg;

architecture bhv of reg is
begin
    process(clk, rst)
    begin
        if rst = '1' then
            output <= (others => '0');
        elsif rising_edge(clk) then
            if en = '1' then
                output <= input;
            end if;
        end if;
    end process;
end bhv;

--counter entity
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity counter is
    port(
        clk       : in std_logic;
        rst       : in std_logic;
        tick      : in std_logic;
        back_tick : in std_logic;
        go        : in std_logic;
        size      : in std_logic_vector(16 downto 0);
        full      : out std_logic;
        empty     : out std_logic;
        count     : out std_logic_vector(16 downto 0)
    );
end counter;

architecture bhv of counter is
    signal size_r  : std_logic_vector(size'range);
    signal counter : std_logic_vector(16 downto 0) := (others => '0');

    type state_type is (S_INIT, S_EXECUTE);
    signal counter_state : state_type := S_INIT;
begin
    process(clk, rst)
    begin
        if rst = '1' then
            counter       <= (others => '0');
            counter_state <= S_INIT;

        elsif rising_edge(clk) then
            case counter_state is
                when S_INIT =>
                    counter <= (others => '0');
                    if go = '1' then
                        size_r <= size;
                        counter_state <= S_EXECUTE;
                    end if;

                when S_EXECUTE =>
                    if tick = '1' and back_tick = '0' then
                        counter <= std_logic_vector(unsigned(counter)+1);
                    elsif back_tick = '1' and tick = '0' then
                        counter <= std_logic_vector(unsigned(counter)-1);
                    end if;
            end case;
        end if;
    end process;

    process(counter, size_r)
    begin
        if unsigned(counter) >= unsigned(size_r) then
            full  <= '1';
            empty <= '0';
        else
            full  <= '0';
            empty <= '1';
        end if;
    end process;

    count <= counter;
end bhv;

-- convilution buffer
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity conv_buffer is
    generic(
        inverse_output : std_logic;
        input_width    : positive;
        num_inputs     : positive
    );
    port(
        clk          : in  std_logic;
        rst          : in  std_logic;
        go           : in  std_logic;
        din          : in  std_logic_vector(input_width-1 downto 0);
        dout         : out std_logic_vector(input_width-1 downto 0);
        wr_en        : in  std_logic;
        rd_en        : in  std_logic;
        output_en    : in  std_logic;
        full         : out std_logic;
        empty        : out std_logic;
        output       : out std_logic_vector(input_width*num_inputs -1 downto 0);
        output_valid : out std_logic
    );
end conv_buffer;

architecture bhv of conv_buffer is
    type output_array_t is array(integer range <>) of std_logic_vector(input_width-1 downto 0);
    signal output_array : output_array_t(0 to num_inputs-1);

    signal count : std_logic_vector(16 downto 0);
begin
    REG0 : entity work.reg
        generic map(WIDTH => input_width)
        port map(
            clk    => clk,
            rst    => rst,
            en     => wr_en,
            input  => din,
            output => output_array(0)
        );

    -- shift register chain
    GEN_REGS : for i in 1 to num_inputs-1 generate
        R : entity work.reg
            generic map(WIDTH => input_width)
            port map(
                clk    => clk,
                rst    => rst,
                en     => wr_en,
                input  => output_array(i-1),
                output => output_array(i)
            );
    end generate;

    -- vectorize output
    GEN_VEC_NORM : if inverse_output = '0' generate
        G : for i in 0 to num_inputs-1 generate
            output((i+1)*input_width-1 downto i*input_width) <= output_array(i);
        end generate;
    end generate;

    GEN_VEC_REV : if inverse_output = '1' generate
        G : for i in 0 to num_inputs-1 generate
            output((i+1)*input_width-1 downto i*input_width) <= output_array(num_inputs-1-i);
        end generate;
    end generate;

    U_CNT : entity work.counter
        port map(
            clk       => clk,
            rst       => rst,
            tick      => wr_en,
            back_tick => rd_en,
            go        => '1',
            size      => std_logic_vector(to_unsigned(num_inputs, 17)),
            full      => full,
            empty     => empty,
            count     => count
        );

    --return element at current count
    process(clk)
    begin
        if rising_edge(clk) then
            if rd_en = '1' then
                --dout <= output_array(to_integer(unsigned(count))-1);
                if unsigned(count) > 0 and unsigned(count) <= num_inputs then
                    dout <= output_array(to_integer(unsigned(count))-1);
                else
                    dout <= (others => '0');  -- safe padding value
                end if;
            end if;
        end if;
    end process;

    output_valid <= output_en;
end bhv;

-- ============================================================================
-- MAIN USER APPLICATION WITH CONVOLUTION PIPELINE
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.std_logic_unsigned.all;
use ieee.math_real.all;
--library STD, WORK; use STD.STANDARD.all;

use work.config_pkg.all;
use work.user_pkg.all;
use work.math_custom.all;

entity user_app is
    port(
        clk : in std_logic;
        rst : in std_logic;
        mmap_wr_en   : in  std_logic;
        mmap_wr_addr : in  std_logic_vector(MMAP_ADDR_RANGE);
        mmap_wr_data : in  std_logic_vector(MMAP_DATA_RANGE);
        mmap_rd_en   : in  std_logic;
        mmap_rd_addr : in  std_logic_vector(MMAP_ADDR_RANGE);
        mmap_rd_data : out std_logic_vector(MMAP_DATA_RANGE);

        ram0_rd_rd_en : out std_logic;
        ram0_rd_go    : out std_logic;
        ram0_rd_valid : in  std_logic;
        ram0_rd_data  : in  std_logic_vector(RAM0_RD_DATA_RANGE);
        ram0_rd_addr  : out std_logic_vector(RAM0_ADDR_RANGE);
        ram0_rd_size  : out std_logic_vector(RAM0_RD_SIZE_RANGE);
        ram0_rd_done  : in  std_logic;

        debug_ram0_rd_count      : in std_logic_vector(RAM0_RD_SIZE_RANGE);
        debug_ram0_rd_start_addr : in std_logic_vector(RAM0_ADDR_RANGE);
        debug_ram0_rd_addr       : in std_logic_vector(RAM0_ADDR_RANGE);
        debug_ram0_rd_size       : in std_logic_vector(C_RAM0_ADDR_WIDTH downto 0);
        debug_ram0_rd_prog_full  : in std_logic;
        debug_ram0_rd_empty      : in std_logic;

        ram1_wr_ready : in  std_logic;
        ram1_wr_go    : out std_logic;
        ram1_wr_valid : out std_logic;
        ram1_wr_data  : out std_logic_vector(RAM1_WR_DATA_RANGE);
        ram1_wr_addr  : out std_logic_vector(RAM1_ADDR_RANGE);
        ram1_wr_size  : out std_logic_vector(RAM1_WR_SIZE_RANGE);
        ram1_wr_done  : in  std_logic
    );
end user_app;

architecture bhv of user_app is
    signal go          : std_logic;
    signal clear       : std_logic;
    signal sw_rst      : std_logic;
    signal signal_size : std_logic_vector(RAM0_RD_SIZE_RANGE);
    signal kernel_data : std_logic_vector(KERNEL_WIDTH_RANGE);
    signal kernel_load : std_logic;
    signal kernel_ready: std_logic;
    signal done        : std_logic;

    -- buffer signals
    signal signal_buffer_full        : std_logic;
    signal signal_buffer_output      : std_logic_vector(C_KERNEL_WIDTH*C_KERNEL_SIZE-1 downto 0);
    signal signal_buffer_rd_en       : std_logic;
    signal signal_buffer_wr_en       : std_logic;
    signal signal_buffer_output_valid: std_logic;
    signal signal_output_en          : std_logic;

    signal kernel_buffer_full        : std_logic;
    signal kernel_buffer_output      : std_logic_vector(C_KERNEL_WIDTH*C_KERNEL_SIZE-1 downto 0);
    signal kernel_output_en          : std_logic;
    signal kernel_buffer_output_valid: std_logic;

    -- convolution signals
    signal conv_go         : std_logic := '0';
    signal conv_go_d : std_logic := '0';
    signal conv_output     : std_logic_vector(C_KERNEL_WIDTH+C_KERNEL_WIDTH+clog2(C_KERNEL_SIZE)-1 downto 0);
    signal conv_input_valid: std_logic;
    signal delay_input     : std_logic_vector(0 downto 0);
    signal delay_output    : std_logic_vector(0 downto 0);
    
    signal sig_count : std_logic_vector(RAM0_RD_SIZE_RANGE):= (others => '0'); --debug signal
    signal wr1_count : integer := 0; --debug signal
    signal kernel_size : std_logic_vector(RAM0_RD_SIZE_RANGE);
    signal less_than_kernel_size : std_logic := '1';

begin

    kernel_size <= std_logic_vector(to_unsigned(C_KERNEL_SIZE, sig_count'length));
    
    process(clk)--test, get rid of
    begin
        if rising_edge(clk) then
            if signal_buffer_wr_en = '1' then
                sig_count <= std_logic_vector(unsigned(sig_count) + 1);
            end if;
            if (unsigned(sig_count) < unsigned(kernel_size)) then
                less_than_kernel_size <= '1';
            else
                less_than_kernel_size <= '0';
            end if;
        end if;
    end process;

    -- memory map
    U_MMAP : entity work.memory_map
        port map(
            clk     => clk,
            rst     => rst,
            wr_en   => mmap_wr_en,
            wr_addr => mmap_wr_addr,
            wr_data => mmap_wr_data,

            rd_en   => mmap_rd_en,
            rd_addr => mmap_rd_addr,
            rd_data => mmap_rd_data,

            go           => go,
            clear        => clear,
            sw_rst       => sw_rst,
            signal_size  => signal_size,
            kernel_data  => kernel_data,
            kernel_load  => kernel_load,
            kernel_ready => kernel_ready,
            done         => done
        );

    ram0_rd_addr <= (others => '0');
    ram1_wr_addr <= (others => '0');


    -- kernel buffer
    U_KERNEL_BUFFER : entity work.conv_buffer
        generic map(
            inverse_output => '1',
            input_width    => C_KERNEL_WIDTH,
            num_inputs     => C_KERNEL_SIZE
        )
        port map(
            clk          => clk,
            rst          => rst,
            go           => go,
            din          => kernel_data,
            dout         => open,
            wr_en        => kernel_load,
            rd_en        => '0',
            output_en    => kernel_output_en,
            full         => kernel_buffer_full,
            empty        => kernel_ready,
            output       => kernel_buffer_output,
            output_valid => kernel_buffer_output_valid
        );

    -- signal buffer
    U_SIGNAL_BUFFER : entity work.conv_buffer
        generic map(
            inverse_output => '0',
            input_width    => C_KERNEL_WIDTH,
            num_inputs     => C_KERNEL_SIZE
        )
        port map(
            clk          => clk,
            rst          => rst,
            go           => go,
            din          => ram0_rd_data,
            dout         => open,
            wr_en        => signal_buffer_wr_en,
            rd_en        => signal_buffer_rd_en,
            output_en    => signal_output_en,
            full         => signal_buffer_full,
            empty        => open,
            output       => signal_buffer_output,
            output_valid => signal_buffer_output_valid
        );


    -- ram0 control
    ram0_rd_go <= go;
        
    signal_buffer_wr_en <= (ram0_rd_valid and ram1_wr_ready and less_than_kernel_size);
           
    ram0_rd_rd_en <= signal_buffer_wr_en;

    ram0_rd_size <= std_logic_vector(to_unsigned(to_integer(unsigned(signal_size)) + (C_KERNEL_SIZE-1), ram0_rd_size'length));

    -- convolution control    
    process(clk)
    begin
        if rising_edge(clk) then
        
            if rst = '1' or clear = '1' then
                conv_go <= '0';
    
            -- Unlock convolution when fully ready
            elsif signal_buffer_full = '1' and kernel_buffer_full = '1'then
                if wr1_count >= (to_integer(unsigned(signal_size)) + C_KERNEL_SIZE - 1) then
                    conv_go <= '0';
                else
                    conv_go <= '1';
                end if;
            end if;
        end if;
    end process;

    signal_buffer_rd_en <= conv_go;
    signal_output_en    <= conv_go;
    kernel_output_en    <= conv_go;

    conv_input_valid <= signal_buffer_output_valid and kernel_buffer_output_valid;

    -- convolution pipeline
    U_CONV : entity work.mult_add_tree(unsigned_arch)
        generic map(
            num_inputs    => C_KERNEL_SIZE,
            input1_width  => C_KERNEL_WIDTH,
            input2_width  => C_KERNEL_WIDTH
        )
        port map(
            clk    => clk,
            rst    => rst,
            en     => ram1_wr_ready,
            input1 => kernel_buffer_output,
            input2 => signal_buffer_output,
            output => conv_output
        );

    -- output saturation + dma write
    -----------------------------------------------------------------
    process(conv_output)
    begin
        if unsigned(conv_output) >= 65535 then
            ram1_wr_data <= (others => '1'); -- 0xFFFF
        else
            ram1_wr_data <= conv_output(ram1_wr_data'range);
        end if;
    end process;

   process(clk)
    begin
        if rising_edge(clk) then
            conv_go_d <= conv_go;
            ram1_wr_go <= '0';
    
            if conv_go = '1' and conv_go_d = '0' then
                -- start write dma
                ram1_wr_go <= '1';
            end if;
        end if;
    end process;
    ram1_wr_size <= std_logic_vector(to_unsigned(to_integer(unsigned(signal_size)) + (C_KERNEL_SIZE - 1), ram1_wr_size'length));

    -- delay pipeline for write_valid
    delay_input(0) <= conv_input_valid;

    U_DELAY : entity work.delay
        generic map(
            CYCLES       => C_KERNEL_SIZE + clog2(C_KERNEL_SIZE),
            WIDTH        => 1,
            RESET_VALUE  => "0"
        )
        port map(
            clk    => clk,
            rst    => rst,
            en     => ram1_wr_ready,
            input  => delay_input,
            output => delay_output
        );

    ram1_wr_valid <= delay_output(0);
    
    process(clk)
    begin
        if rising_edge(clk) then 
            if delay_output(0) = '1' then
                wr1_count <= wr1_count + 1;
            end if;
        end if;
    end process;

    done <= ram1_wr_done;

end bhv;
