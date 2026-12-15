using UnrealBuildTool;

public class MMDGMorphRuntime : ModuleRules
{
    public MMDGMorphRuntime(ReadOnlyTargetRules Target) : base(Target)
    {
        PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
        PublicDependencyModuleNames.AddRange(new[]
        {
            "Core", "CoreUObject", "Engine", "Json", "JsonUtilities"
        });
    }
}
