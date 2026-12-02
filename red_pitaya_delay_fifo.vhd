--------------------------------------------------------------------------------
-- red_pitaya_delay_fifo.vhd
--
-- RFID relay-attack project - adjustable-delay relay path (VHDL version of
-- red_pitaya_delay_fifo.v).
--
-- Replaces the native digital_loop passthrough (red_pitaya_top.sv,
-- dac_dat_a/b <= digital_loop[1] ? adc_dat[...] : ...) with a controllable
-- delay line: each incoming ADC sample is written into a circular buffer
-- and replayed on the DAC output a programmable number of clock cycles
-- later. This lets you sweep the relay delay and find the point where the
-- reader/tag exchange breaks down against the ISO 14443 FDT (Frame Delay
-- Time) tolerance.
--
-- Instantiate ONE copy per direction:
--   - channel A : IN1 (reader -> relay)  -> OUT1 (relay -> tag)
--   - channel B : IN2 (tag -> relay)     -> OUT2 (relay -> reader)
-- with independent delay_i values, so each direction's delay can be swept
-- separately.
--
-- Note on AW/depth: buffer depth = 2**AW samples (power of 2 by
-- construction), so the read-pointer subtraction below wraps around
-- modulo the depth automatically - no explicit modulo operator needed.
-- AW = 12 => depth = 4096 samples (matches the DEPTH = 4096 used in the
-- Verilog version).
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity red_pitaya_delay_fifo is
  generic (
    DW : integer := 14;   -- sample width (matches ADC/DAC data width in red_pitaya_top.sv)
    AW : integer := 12    -- buffer address width -> depth = 2**AW samples (4096 by default)
  );
  port (
    clk_i      : in  std_logic;                           -- shared ADC/DAC clock (dac_clk_1x, 125 MHz)
    rstn_i     : in  std_logic;                            -- active-low reset

    dat_i      : in  std_logic_vector(DW-1 downto 0);      -- incoming ADC sample (e.g. adc_dat(0) for channel A)
    dat_o      : out std_logic_vector(DW-1 downto 0);      -- delayed sample, to be driven onto the DAC path

    delay_i    : in  std_logic_vector(AW-1 downto 0);      -- delay in clock cycles (0 .. 2**AW-1), from a control register
    delay_en_i : in  std_logic                             -- '0' = pure 1-cycle bypass (dat_o = dat_i), '1' = delayed path active
  );
end entity red_pitaya_delay_fifo;

architecture rtl of red_pitaya_delay_fifo is

  -- Circular buffer. For a Zynq-7010 this infers a small block RAM (2**AW * DW bits).
  type ram_type is array (0 to (2**AW)-1) of std_logic_vector(DW-1 downto 0);
  signal buf_mem : ram_type := (others => (others => '0'));

  signal wr_ptr : unsigned(AW-1 downto 0) := (others => '0');
  signal rd_ptr : unsigned(AW-1 downto 0);

begin

  -- Read pointer = write pointer minus the requested delay. Fixed-width
  -- unsigned subtraction wraps modulo 2**AW automatically.
  rd_ptr <= wr_ptr - unsigned(delay_i);

  write_proc : process(clk_i)
  begin
    if rising_edge(clk_i) then
      if rstn_i = '0' then
        wr_ptr <= (others => '0');
      else
        buf_mem(to_integer(wr_ptr)) <= dat_i;
        wr_ptr                     <= wr_ptr + 1;
      end if;
    end if;
  end process write_proc;

  read_proc : process(clk_i)
  begin
    if rising_edge(clk_i) then
      if rstn_i = '0' then
        dat_o <= (others => '0');
      else
        if delay_en_i = '1' then
          dat_o <= buf_mem(to_integer(rd_ptr));
        else
          dat_o <= dat_i;
        end if;
      end if;
    end if;
  end process read_proc;

end architecture rtl;
