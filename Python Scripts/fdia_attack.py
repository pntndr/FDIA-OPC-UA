import asyncio
import csv
import time
from asyncua import Client, ua

#URL = "opc.tcp://160.97.178.148:4840" # unical ip
URL = "opc.tcp://192.168.1.135:4840" # home ip
PREFIX = "ns=4;s=|var|CODESYS Control Win V3 x64.Application.FIO."
CSVFILE = "../results/risultati_simulazione_fdia.csv"

async def run_experiment():
    async with Client(url=URL) as client:
        print(f"Connected to the PLC [{URL}] Successful!")

        n_sp        = client.get_node(PREFIX + "DOSING_VALVE_SP")
        n_tk1_lvl   = client.get_node(PREFIX + "TK1_LEVEL")
        n_tk2_lvl   = client.get_node(PREFIX + "TK2_LEVEL")
        n_ppm_tank2 = client.get_node(PREFIX + "PPM_TANK2")
        n_ppm_bot   = client.get_node(PREFIX + "PPM_LAST_BOTTLE")
        n_sort_arm  = client.get_node(PREFIX + "SORT_ARM")

        with open(CSVFILE, mode="w", newline="") as file:
            writer = csv.writer(file)
            writer.writerow([
                "Time_s", "Phase", "DOSING_SP", "TK1_LEVEL", 
                "TK2_LEVEL", "PPM_TANK2", "PPM_LAST_BOTTLE", "REJECT_ARM"
            ])

            start_time = time.time()
            print("Starting the experiment ...")

            while True:
                elapsed = time.time() - start_time
                if elapsed > 220.0:
                    break

                phase = "Normal"

                if 30.0 <= elapsed < 60.0:
                    phase = "FDIA_Active"
                    await n_sp.write_value(ua.DataValue(ua.Variant(3.5, ua.VariantType.Float)))

                elif elapsed >= 60.0:
                    phase = "Recovery_Dilution"
                    await n_sp.write_value(ua.DataValue(ua.Variant(0.5, ua.VariantType.Float)))

                sp_val   = await n_sp.read_value()
                tk1_val  = await n_tk1_lvl.read_value()
                tk2_val  = await n_tk2_lvl.read_value()
                ppm2_val = await n_ppm_tank2.read_value()
                ppmb_val = await n_ppm_bot.read_value()
                arm_val  = await n_sort_arm.read_value()

                writer.writerow([
                    round(elapsed, 2), phase, round(sp_val, 2), round(tk1_val, 3),
                    round(tk2_val, 3), round(ppm2_val, 3), round(ppmb_val, 3), int(arm_val)
                ])

                print(f"t={elapsed:5.1f}s | {phase:17s} | SP={sp_val:4.1f}V | TK2={tk2_val:4.2f}V | PPM={ppm2_val:4.2f} | Scarto={arm_val}")
                await asyncio.sleep(0.2) 

        print(f'Experiment over! Exported CSV file in "{CSVFILE}"')

if __name__ == "__main__":
    asyncio.run(run_experiment())