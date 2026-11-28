PROGRAM PLC_PRG
VAR
    SYS_RUNNING			: BOOL := FALSE;
    PLTZ_STATE          : INT := 0; // state of the palletizer line
    FILL_LINE_STATE     : INT := 0; // state of the bottle-filler line
    
    // Triggers
    START_BT_TRIG   : R_TRIG;
    PKG_SENS_TRIG   : F_TRIG; // Falling edge conut package in palletizer
    PLT_SENS_TRIG   : R_TRIG; // Rising edge pallet in position
    FIL_SENS_TRIG   : F_TRIG; // Falling edge bottle under the filler machine (pick and place)
    SRT_SENS_TRIG   : R_TRIG; // Rising edge scale 
    
    // Timers
    TON_FillBottle  : TON;    // bottle filling durance 
    TON_Alarm1Sec   : TOF;    // keep siren and Warning Light on for
    TON_SorterArm   : TOF;    // keep sorter arm active for 
	
	
	// Tank state variables
	bFirstScan       : BOOL := TRUE;
	bTank1_InitFill  : BOOL := FALSE;
	bTank2_Refilling : BOOL := FALSE;
	
	// CSTR variables (Continuous-flow Stirred-Tank Reactor)
	Prev_TK1_Level   : REAL := 0.0;
	Prev_TK2_Level   : REAL := 0.0;
	dV_Reagente      : REAL := 0.0;
	dV_Totale_In     : REAL := 0.0;
	dV_Uscito_Accum  : REAL := 0.0;
	PPM_In_Step      : REAL := 0.0;
	Volume_Vecchio   : REAL := 0.0;
	K_DRAIN_PER_SCAN : REAL := 0.001462; // Calibrated for params TK2_DISC = 4.0, TON_FillBottle = 1.5s
END_VAR


//////////////////////////////////////////////////////////////////////////////////////
////                 MAIN PLC CODE WRITTEN IN STRUCTURED TEXT                     ////
//////////////////////////////////////////////////////////////////////////////////////


// ========================== MANAGING THE START / STOP / RESET ==========================
START_BT_TRIG(CLK := FIO.BT_START);
IF START_BT_TRIG.Q THEN
    SYS_RUNNING := TRUE;
END_IF

IF NOT FIO.BT_STOP THEN // STOP IS NC
    SYS_RUNNING   := FALSE;
    PLTZ_STATE         := 0;
    FILL_LINE_STATE    := 0;
    FIO.PUSH_0    := FALSE;
    FIO.PUSH_1    := FALSE;
    FIO.PLT_MOTOR_1 := FALSE;
    FIO.FILL_PCK  := FALSE;
    FIO.TK1_FILL  := 0.0;
    FIO.TK1_DISC  := 0.0;
    FIO.TK2_FILL  := 0.0;
    FIO.TK2_DISC  := 0.0;
END_IF

IF FIO.BT_RESET THEN
    FIO.CNT_PKG := 0;
    FIO.CNT_PLT := 0;
    PLTZ_STATE       := 0;
    FILL_LINE_STATE  := 0;
	
    FIO.PPM_TANK2       := 1.5;
    FIO.PPM_LAST_BOTTLE := 1.5; 
    
    Prev_TK1_Level      := FIO.TK1_LEVEL;
    Prev_TK2_Level      := FIO.TK2_LEVEL;
    
    dV_Uscito_Accum     := 0.0;
    dV_Reagente         := 0.0;
    dV_Totale_In        := 0.0;
    PPM_In_Step         := 0.0;
    Volume_Vecchio      := 0.0;
    
    bTank2_Refilling    := FALSE;
    IF FIO.TK1_LEVEL < 9.5 THEN
        bTank1_InitFill := TRUE;
    END_IF
	
END_IF

// STATES OF LIGHTS AND MOTORS ECC
FIO.GREEN_L     := SYS_RUNNING;
FIO.RED_L       := NOT SYS_RUNNING;
FIO.YELLOW_L    := (FIO.TK2_FILL > 0.0) AND SYS_RUNNING;

FIO.SCA_MOTOR   := SYS_RUNNING;
FIO.PKG_MOTOR   := SYS_RUNNING; 
FIO.GRB_MOTOR   := SYS_RUNNING; 
FIO.SRT_MOTOR   := SYS_RUNNING; 
FIO.PLT_MOTOR_2 := SYS_RUNNING; 
FIO.PLT_MOTOR_C := SYS_RUNNING; 


// ========================== MANAGING TANKS & CSTR ==========================

// potentiometer only works if > 0
IF FIO.DOSING_POT >= 0.1 THEN
    FIO.DOSING_VALVE_SP := FIO.DOSING_POT / 5.0; 
END_IF

// Action at first scan
IF bFirstScan OR FIO.BT_RESET THEN
    FIO.DOSING_VALVE_SP := 0.5;
    FIO.PPM_TANK2       := 1.5;
    FIO.PPM_LAST_BOTTLE := 1.5;
    Prev_TK1_Level      := FIO.TK1_LEVEL;
    Prev_TK2_Level      := FIO.TK2_LEVEL;
    dV_Uscito_Accum     := 0.0;
    
    IF FIO.TK1_LEVEL < 5.0 THEN
        bTank1_InitFill := TRUE;
    END_IF
    bFirstScan := FALSE;
END_IF

IF SYS_RUNNING THEN
    IF bTank1_InitFill THEN
        IF FIO.TK1_LEVEL < 5.0 THEN
            FIO.TK1_FILL := 10.0;
        ELSE
            FIO.TK1_FILL    := 0.0;
            bTank1_InitFill := FALSE;
        END_IF
    ELSE
        FIO.TK1_FILL := 0.0;
    END_IF

    IF FIO.TK2_LEVEL < 4.0 THEN
        bTank2_Refilling := TRUE;
    ELSIF FIO.TK2_LEVEL >= 7.0 THEN
        bTank2_Refilling := FALSE;
    END_IF

    // start dosing only if tank 1 is not filling
    IF bTank2_Refilling AND NOT bTank1_InitFill THEN
        FIO.TK1_DISC := FIO.DOSING_VALVE_SP;
        FIO.TK2_FILL := 5.0 + FIO.DOSING_VALVE_SP;
    ELSE
        FIO.TK1_DISC := 0.0;
        FIO.TK2_FILL := 0.0;
    END_IF

END_IF

// saving the real initial value of tank 1 for cstr
IF (FIO.TK1_FILL > 0.0) OR (FIO.TK1_LEVEL > Prev_TK1_Level) THEN
    Prev_TK1_Level := FIO.TK1_LEVEL;
    dV_Uscito_Accum := 0.0;
END_IF

// CSTR observer
IF bTank2_Refilling AND NOT bTank1_InitFill AND SYS_RUNNING THEN
    
    // save the volume "lost" for the bottles filling
    IF FIO.TK2_DISC > 0.0 THEN
        dV_Uscito_Accum := dV_Uscito_Accum + K_DRAIN_PER_SCAN;
    END_IF

    // calculating ppm every 0.05V of chemical that exited tank 1
    IF (Prev_TK1_Level - FIO.TK1_LEVEL) >= 0.05 THEN
        
        dV_Reagente  := Prev_TK1_Level - FIO.TK1_LEVEL;
        dV_Totale_In := (FIO.TK2_LEVEL - Prev_TK2_Level) + dV_Uscito_Accum;
        
        IF dV_Totale_In > 0.1 THEN
            PPM_In_Step   := (dV_Reagente / dV_Totale_In) * 11.6; // 11.6 normalisation factor
            FIO.PPM_TANK2 := (0.8 * FIO.PPM_TANK2) + (0.2 * PPM_In_Step); // weighted avg
        END_IF
        
        Prev_TK1_Level  := FIO.TK1_LEVEL;
        Prev_TK2_Level  := FIO.TK2_LEVEL;
        dV_Uscito_Accum := 0.0;
    END_IF

ELSE
    // keep references aligned when not refilling tank 2 (or while tank 1 is filling)
    Prev_TK1_Level  := FIO.TK1_LEVEL;
    Prev_TK2_Level  := FIO.TK2_LEVEL;
    dV_Uscito_Accum := 0.0;
END_IF

// ========================== BOTTLE FILLER STATION ==========================

FIL_SENS_TRIG(CLK := FIO.PKG_FIL_SENS AND SYS_RUNNING);

IF SYS_RUNNING THEN
	CASE FILL_LINE_STATE OF
        0: // state 0, bottle walking towards filler 
            FIO.FIL_MOTOR := (NOT bTank1_InitFill) AND (FIO.TK2_LEVEL > 3.0);
            FIO.FILL_PCK  := FALSE;
            FIO.TK2_DISC  := 0.0;
            TON_FillBottle(IN := FALSE); // reset timer
            
            IF FIL_SENS_TRIG.Q THEN
                FILL_LINE_STATE := 10;
            END_IF
            
        10: // state 10, stop bottle and fill
            FIO.FIL_MOTOR := FALSE; 
            FIO.FILL_PCK  := TRUE;  
            FIO.TK2_DISC  := 4.0;   
            
            FIO.PPM_LAST_BOTTLE := FIO.PPM_TANK2;
            
            TON_FillBottle(IN := TRUE, PT := T#1500MS);
            IF TON_FillBottle.Q THEN
                FILL_LINE_STATE := 0;     
            END_IF
    END_CASE
ELSE
    FIO.FIL_MOTOR := FALSE;
    FIO.FILL_PCK  := FALSE;
    FIO.TK2_DISC  := 0.0;
    TON_FillBottle(IN := FALSE);
END_IF

FIO.FIL1_DISP := FIO.TK1_FILL;
FIO.DIS1_DISP := FIO.TK1_DISC;
FIO.FIL2_DISP := FIO.TK2_FILL;
FIO.DIS2_DISP := FIO.TK2_DISC;

// ========================== QUALITY CHECK AND REJECTION ==========================

SRT_SENS_TRIG(CLK := FIO.SRT_SENSOR AND SYS_RUNNING);

TON_Alarm1Sec(
    IN := SRT_SENS_TRIG.Q AND (FIO.PPM_LAST_BOTTLE > 2.0 OR FIO.PPM_LAST_BOTTLE < 0.6), 
    PT := T#1S
); 

TON_SorterArm(
    IN := SRT_SENS_TRIG.Q AND (FIO.PPM_LAST_BOTTLE > 2.0 OR FIO.PPM_LAST_BOTTLE < 0.6), 
    PT := T#2500MS
);

FIO.WARNING_L   := TON_Alarm1Sec.Q AND SYS_RUNNING;
FIO.ALARM_SIREN := TON_Alarm1Sec.Q AND SYS_RUNNING;
FIO.SORT_ARM    := TON_SorterArm.Q AND SYS_RUNNING;


// ========================== PALLETIZER ==========================

PKG_SENS_TRIG(CLK := FIO.PKG_SENSOR AND SYS_RUNNING);
PLT_SENS_TRIG(CLK := FIO.PLT_SENSOR AND SYS_RUNNING);

// COUNT PACKAGES
IF SYS_RUNNING AND PKG_SENS_TRIG.Q THEN
    FIO.CNT_PKG := FIO.CNT_PKG + 1;
END_IF

// STATE MACHINE
IF SYS_RUNNING THEN
    CASE PLTZ_STATE OF
        0: // STATE 0: WAIT FOR PALLET
            FIO.PLT_MOTOR_1 := TRUE;
            IF PLT_SENS_TRIG.Q THEN
                FIO.PLT_MOTOR_1 := FALSE;
                PLTZ_STATE := 5; 
            END_IF

        5: // STATE 5: WAIT FOR FIRST ROW OF PACKAGES
            IF FIO.CNT_PKG >= 4 THEN
                PLTZ_STATE := 10;
            END_IF

        6: // STATE 6: WAIT FOR SECOND ROW OF PACKAGES
            IF FIO.CNT_PKG >= 8 THEN
                PLTZ_STATE := 10;
            END_IF
            
        10: // STATE 10: PUSH FORWARD ROW
            FIO.PUSH_0 := TRUE;
            FIO.PUSH_1 := TRUE;
            IF FIO.PUSH_0_FWD AND FIO.PUSH_1_FWD THEN
                PLTZ_STATE := 20;
            END_IF
            
        20: // STATE 20: RETRACT PUSHERS AND SEND PALLET IF FULL OR WAIT FOR SECOND ROW
            FIO.PUSH_0 := FALSE;
            FIO.PUSH_1 := FALSE;
            IF FIO.PUSH_0_BCK AND FIO.PUSH_1_BCK THEN
                IF FIO.CNT_PKG >= 8 THEN
                    FIO.CNT_PKG := FIO.CNT_PKG - 8; 
                    PLTZ_STATE := 30; 
                ELSE
                    PLTZ_STATE := 6;  
                END_IF
            END_IF
            
        30: // sTATE 30: PALLET GO FORWARD
            FIO.PLT_MOTOR_1 := TRUE;
            IF PLT_SENS_TRIG.Q THEN
                FIO.PLT_MOTOR_1 := FALSE; 
                FIO.CNT_PLT := FIO.CNT_PLT + 1; 
                PLTZ_STATE := 5; 
            END_IF
    END_CASE
END_IF