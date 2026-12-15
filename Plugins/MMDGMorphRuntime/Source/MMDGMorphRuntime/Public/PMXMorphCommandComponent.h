#pragma once

#include "CoreMinimal.h"
#include "Components/ActorComponent.h"
#include "PMXMorphCommandComponent.generated.h"

class USkeletalMeshComponent;
class UMaterialInstanceDynamic;

/**
 * Applies a snapshot produced by tools/pmx_morph_runtime.py.
 *
 * Call LoadCommandsFromFile, then ApplyCommands after the skeletal animation
 * pose has been evaluated. Bone transforms are applied in component space.
 */
UCLASS(ClassGroup=(MMDG), meta=(BlueprintSpawnableComponent))
class MMDGMORPHRUNTIME_API UPMXMorphCommandComponent : public UActorComponent
{
    GENERATED_BODY()

public:
    UPMXMorphCommandComponent();

    UPROPERTY(EditAnywhere, BlueprintReadWrite, Category="MMDG|Morph")
    TObjectPtr<USkeletalMeshComponent> TargetMesh;

    UPROPERTY(EditAnywhere, BlueprintReadWrite, Category="MMDG|Morph")
    bool bCreateDynamicMaterials = true;

    UPROPERTY(EditAnywhere, BlueprintReadWrite, Category="MMDG|Morph")
    bool bApplyVertexMorphs = true;

    // Explicitly configure the validated PMX-to-Unreal axis and unit conversion.
    UPROPERTY(EditAnywhere, BlueprintReadWrite, Category="MMDG|Morph")
    FTransform SourceToUnrealTransform = FTransform::Identity;

    UFUNCTION(BlueprintCallable, Category="MMDG|Morph")
    bool LoadCommandsFromFile(const FString& JsonFilePath);

    UFUNCTION(BlueprintCallable, Category="MMDG|Morph")
    bool ApplyCommands();

    UFUNCTION(BlueprintCallable, Category="MMDG|Morph")
    void ClearCachedBoneBases();

private:
    TSharedPtr<class FJsonObject> CommandRoot;
    TMap<int32, FName> BoneNames;
    TMap<FName, FTransform> BoneBaseTransforms;
    TArray<TObjectPtr<UMaterialInstanceDynamic>> DynamicMaterials;
    TSet<FName> AppliedVertexMorphNames;

    bool ReadVector(const TSharedPtr<FJsonObject>& Object, const FString& Field, FVector& Out) const;
    bool ReadQuaternion(const TSharedPtr<FJsonObject>& Object, const FString& Field, FQuat& Out) const;
    void ApplyMaterialCommands(const TSharedPtr<FJsonObject>& MaterialCommands);
    void ApplyVertexMorphCommands(const TSharedPtr<FJsonObject>& MorphCommands);
};
