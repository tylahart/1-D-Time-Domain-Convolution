--Tyla Hart 84821468
--James Woelke 53284133

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dram_rd is
    port(
        dram_clk : in std_logic;
        user_clk : in std_logic;
        dram_rst : in std_logic;
        user_rst : in std_logic;
        go       : in std_logic;
        rd_en    : in std_logic;
        stall    : in std_logic;
        start_addr : in std_logic_vector(14 downto 0);
        size       : in std_logic_vector(16 downto 0);  -- # of 16-bit samples
        valid      : out std_logic;
        data       : out std_logic_vector(15 downto 0);
        done       : out std_logic;

        debug_count          : out std_logic_vector(16 downto 0);
        debug_dma_size       : out std_logic_vector(15 downto 0);
        debug_dma_start_addr : out std_logic_vector(14 downto 0);
        debug_dma_addr       : out std_logic_vector(14 downto 0);
        debug_dma_prog_full  : out std_logic;
        debug_dma_empty      : out std_logic;

        dram_ready    : in std_logic;
        dram_rd_en    : out std_logic;
        dram_rd_addr  : out std_logic_vector(14 downto 0);
        dram_rd_data  : in std_logic_vector(31 downto 0);
        dram_rd_valid : in std_logic
    );
end;

architecture rtl of dram_rd is

    -- Handshake for 'go' across clock domains
    type src_state is (s_idle, s_wait, s_ack);
    type dst_state is (d_idle, d_recv, d_clear);

    signal st_src : src_state := s_idle;
    signal st_dst : dst_state := d_idle;
    signal go_s1, go_s2 : std_logic := '0';
    signal send_src     : std_logic := '0';
    signal ack_sync1, ack_sync2 : std_logic := '0';
    signal recv_flag    : std_logic := '0';
    signal ack_flag     : std_logic := '0';

    signal go_pulse : std_logic := '0';

    -- DRAM side (dram_clk domain)
    signal addr_r      : unsigned(14 downto 0) := (others=>'0');

    -- Number of 32-bit words still to request from DRAM
    signal reads_left  : unsigned(16 downto 0) := (others=>'0');
    signal active      : std_logic := '0';

    signal fifo_prog_full : std_logic;
    signal fifo_empty     : std_logic;
    signal fifo_rd_en     : std_logic;
    signal fifo_wr_en     : std_logic;
    signal wr_busy, rd_busy : std_logic;
    signal dout_i : std_logic_vector(15 downto 0);
    signal din_r  : std_logic_vector(31 downto 0);
    
    signal fifo_valid : std_logic;
    
    signal req_inflight : std_logic := '0';


    type wr_state_t is (WR_IDLE, WR_FIRST, WR_SECOND);
    signal wr_state : wr_state_t := WR_IDLE;
    signal word_buf : std_logic_vector(31 downto 0);

    -- User side (user_clk domain)
    signal samples_out : unsigned(16 downto 0) := (others => '0');  -- # 16-bit samples
    
    -- FIFO
    component fifo_dram
        port(
            rst         : in std_logic;
            wr_clk      : in std_logic;
            rd_clk      : in std_logic;
            din         : in std_logic_vector(31 downto 0);
            wr_en       : in std_logic;
            rd_en       : in std_logic;
            dout        : out std_logic_vector(15 downto 0);
            full        : out std_logic;
            empty       : out std_logic;
            valid : OUT STD_LOGIC;
            prog_full   : out std_logic;
            wr_rst_busy : out std_logic;
            rd_rst_busy : out std_logic
        );
    end component;

begin

    -- Synchronize 'go' into user_clk domain (go_s1/go_s2)
    -- Uses dual FF
    process(user_clk)
    begin
        if rising_edge(user_clk) then
            if user_rst='1' then
                go_s1 <= '0';
                go_s2 <= '0';
            else
                go_s1 <= go;
                go_s2 <= go_s1;
            end if;
        end if;
    end process;

    -- Sample counter (user_clk domain)
    -- counts 16-bit samples consumed
    process(user_clk)
    begin
        if rising_edge(user_clk) then
            if user_rst = '1' then
                samples_out <= (others => '0');
            elsif (go_s1 = '1' and go_s2 = '0') then
                -- new DMA transaction
                samples_out <= (others => '0');
            elsif (fifo_rd_en = '1') and (samples_out < unsigned(size)) then
                -- each fifo read gives one 16-bit sample to user_app
                samples_out <= samples_out + 1;
            end if;
        end if;
    end process;

    -- Done logic for when number is correct
    done <= '1' when samples_out = unsigned(size) else '0';

    -- Source side handshake FSM (user_clk)
    process(user_clk)
    begin
        if rising_edge(user_clk) then
            if user_rst = '1' then
                st_src   <= s_idle;
                send_src <= '0';
            else
                case st_src is
                    when s_idle =>
                        if go_s1='1' and go_s2='0' then
                            send_src <= '1';
                            st_src   <= s_wait;
                        end if;

                    when s_wait =>
                        if ack_sync2='1' then
                            send_src <= '0';
                            st_src   <= s_ack;
                        end if;

                    when s_ack =>
                        if ack_sync2='0' then
                            st_src <= s_idle;
                        end if;
                end case;
            end if;
        end if;
    end process;

    -- Ack sync from dram_clk back into user_clk
    -- USes dual FF
    process(dram_clk)
    begin
        if rising_edge(dram_clk) then
            if dram_rst = '1' then
                ack_sync1 <= '0';
                ack_sync2 <= '0';
            else
                ack_sync1 <= ack_flag;
                ack_sync2 <= ack_sync1;
            end if;
        end if;
    end process;

    -- Destination-side handshake FSM (dram_clk)
    process(dram_clk)
    begin
        if rising_edge(dram_clk) then
            if dram_rst = '1' then
                st_dst    <= d_idle;
                recv_flag <= '0';
                ack_flag  <= '0';
            else
                case st_dst is
                    when d_idle =>
                        if send_src='1' then
                            recv_flag <= '1';
                            st_dst    <= d_recv;
                        end if;

                    when d_recv =>
                        ack_flag  <= '1';
                        st_dst    <= d_clear;

                    when d_clear =>
                        if send_src='0' then
                            ack_flag  <= '0';
                            recv_flag <= '0';
                            st_dst    <= d_idle;
                        end if;
                end case;
            end if;
        end if;
    end process;

    --start pulse in dram_clk domain
    go_pulse <= recv_flag;

    --DRAM read-side logic (dram_clk)
    --reads_left counts 32-bit words to request = ceil(size/2)
    din_r <= dram_rd_data(15 downto 0) & dram_rd_data(31 downto 16);

    process(dram_clk)
        variable sz         : unsigned(16 downto 0);
        variable dram_reads : unsigned(16 downto 0);
    begin
        if rising_edge(dram_clk) then
            if dram_rst='1' then
                active      <= '0';
                reads_left  <= (others=>'0');
                addr_r      <= (others=>'0');
                dram_rd_en  <= '0';
                req_inflight <= '0';
            else
                -- default
                dram_rd_en <= '0';
                --dram_rd_en <= req_inflight;
                if active = '0' then
                    -- Start new DMA
                    if go_pulse = '1' then
                        active     <= '1';
                        addr_r     <= unsigned(start_addr);
                        reads_left <= unsigned(size);  -- number of 16-bit samples
                        req_inflight <= '0';
                        debug_dma_start_addr <= start_addr;
                        debug_dma_size <= size(15 downto 0);
                    end if;
    
                else
           
                    if req_inflight = '0' then
                        if (reads_left > 0) and (fifo_prog_full = '0') then
                            dram_rd_en     <= '1';
                            dram_rd_addr   <= std_logic_vector(addr_r);
                            req_inflight   <= '1';
                        else
                            dram_rd_en     <= '0';
                        end if;
                    
                    else  -- req_inflight = '1'
                        dram_rd_en     <= '1';
                        dram_rd_addr   <= std_logic_vector(addr_r);
                    
                        if dram_ready = '1' then
                            -- DRAM has accepted this request exactly once
                            req_inflight <= '0';
                            dram_rd_en   <= '0'; -- drop the rd en next cyl
                            addr_r       <= addr_r + 1;
                            reads_left   <= reads_left - 1;
                        end if;
                    end if;
                    
                    if (reads_left = 0) and (fifo_empty = '1') and (req_inflight = '0') then
                        active <= '0';
                    end if;
    
                end if;
            end if;
        end if;
    end process;
    

    -- FIFO instantiation
    fifo_wr_en <= dram_rd_valid;
    
    U_FIFO : fifo_dram
        port map(
            rst         => dram_rst,
            wr_clk      => dram_clk,
            rd_clk      => user_clk,
            din         => din_r,
            wr_en       => fifo_wr_en,
            rd_en       => fifo_rd_en,
            dout        => dout_i,
            full        => open,
            empty       => fifo_empty,
            valid       => fifo_valid,
            prog_full   => fifo_prog_full,
            wr_rst_busy => wr_busy,
            rd_rst_busy => rd_busy
        );

    -- drive data/valid and pop FIFO
    fifo_rd_en <= '1' when (fifo_valid = '1' and rd_en = '1' and stall = '0') else '0';
    data       <= dout_i;
    valid      <= '1' when (fifo_valid = '1') else '0';

    --------------------------------------------------------------------
    -- DEBUG STATEMENTS HERE
    --------------------------------------------------------------------
    debug_count        <= std_logic_vector(reads_left);  -- words remaining
    debug_dma_prog_full <= fifo_prog_full;
    debug_dma_empty     <= fifo_empty;

end rtl;