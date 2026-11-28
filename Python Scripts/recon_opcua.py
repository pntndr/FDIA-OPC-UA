import asyncio
from asyncua import Client

URL = "opc.tcp://192.168.1.135:4840"

async def find_fio(node):
    children = await node.get_children()
    for child in children:
        name = (await child.read_browse_name()).Name
        print(name, child.nodeid)

        if name == "FIO":
            print("\nEXPLORING GVL 'FIO':")
            fio_vars = await child.get_children()
            for v in fio_vars[:45]:
                v_name = (await v.read_browse_name()).Name
                print(v_name, f"\t\t- ns={v.nodeid.NamespaceIndex};s={v.nodeid.Identifier}")
            return

        await find_fio(child)

async def main():
    async with Client(url=URL) as client:
        device_set = client.get_node("ns=2;i=5001") # ns 2 and identifier 5001 to skip all the internal identifier
        await find_fio(device_set)

asyncio.run(main())
