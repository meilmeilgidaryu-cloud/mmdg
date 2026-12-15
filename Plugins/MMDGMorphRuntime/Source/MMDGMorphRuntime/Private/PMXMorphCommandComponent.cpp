#include "PMXMorphCommandComponent.h"

#include "Components/SkeletalMeshComponent.h"
#include "Engine/SkeletalMesh.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Dom/JsonObject.h"
#include "Serialization/JsonReader.h"
#include "Serialization/JsonSerializer.h"
#include "Misc/FileHelper.h"
#include "HAL/PlatformFileManager.h"

namespace
{
    bool JsonArrayToVector(const TArray<TSharedPtr<FJsonValue>>* Values, FVector& Out)
    {
        if (!Values || Values->Num() != 3) return false;
        Out = FVector((*Values)[0]->AsNumber(), (*Values)[1]->AsNumber(),
                      (*Values)[2]->AsNumber());
        return Out.IsFinite();
    }

    bool JsonArrayToColor(const TArray<TSharedPtr<FJsonValue>>* Values, FLinearColor& Out)
    {
        if (!Values || (Values->Num() != 3 && Values->Num() != 4)) return false;
        Out = FLinearColor((*Values)[0]->AsNumber(), (*Values)[1]->AsNumber(),
                           (*Values)[2]->AsNumber(), Values->Num() == 4 ? (*Values)[3]->AsNumber() : 1.0);
        return FMath::IsFinite(Out.R) && FMath::IsFinite(Out.G) &&
               FMath::IsFinite(Out.B) && FMath::IsFinite(Out.A);
    }
}

UPMXMorphCommandComponent::UPMXMorphCommandComponent()
{
    PrimaryComponentTick.bCanEverTick = false;
}

bool UPMXMorphCommandComponent::LoadCommandsFromFile(const FString& JsonFilePath)
{
    FString JsonText;
    if (!FFileHelper::LoadFileToString(JsonText, *JsonFilePath))
    {
        UE_LOG(LogTemp, Error, TEXT("MMDG: Could not read morph command file: %s"), *JsonFilePath);
        return false;
    }

    TSharedPtr<FJsonObject> Parsed;
    const TSharedRef<TJsonReader<>> Reader = TJsonReaderFactory<>::Create(JsonText);
    if (!FJsonSerializer::Deserialize(Reader, Parsed) || !Parsed.IsValid())
    {
        UE_LOG(LogTemp, Error, TEXT("MMDG: Invalid morph command JSON: %s"), *JsonFilePath);
        return false;
    }

    const TArray<TSharedPtr<FJsonValue>>* BoneTable = nullptr;
    if (Parsed->TryGetArrayField(TEXT("bones"), BoneTable) && BoneTable)
    {
        BoneNames.Reset();
        for (const TSharedPtr<FJsonValue>& Value : *BoneTable)
        {
            const TSharedPtr<FJsonObject> Entry = Value->AsObject();
            if (!Entry.IsValid()) continue;
            int32 Index = INDEX_NONE;
            FString Name;
            if (Entry->TryGetNumberField(TEXT("index"), Index) &&
                Entry->TryGetStringField(TEXT("name"), Name) && !Name.IsEmpty())
            {
                BoneNames.Add(Index, FName(*Name));
            }
        }
    }

    CommandRoot = Parsed;
    return true;
}

bool UPMXMorphCommandComponent::ReadVector(
    const TSharedPtr<FJsonObject>& Object, const FString& Field, FVector& Out) const
{
    if (!Object.IsValid()) return false;
    const TArray<TSharedPtr<FJsonValue>>* Values = nullptr;
    return Object->TryGetArrayField(Field, Values) && JsonArrayToVector(Values, Out);
}

bool UPMXMorphCommandComponent::ReadQuaternion(
    const TSharedPtr<FJsonObject>& Object, const FString& Field, FQuat& Out) const
{
    if (!Object.IsValid()) return false;
    const TArray<TSharedPtr<FJsonValue>>* Values = nullptr;
    if (!Object->TryGetArrayField(Field, Values) || !Values || Values->Num() != 4)
        return false;

    // Manifest order is XYZW; Unreal's FQuat constructor is X,Y,Z,W.
    Out = FQuat((*Values)[0]->AsNumber(), (*Values)[1]->AsNumber(),
                (*Values)[2]->AsNumber(), (*Values)[3]->AsNumber());
    if (Out.ContainsNaN() || Out.SizeSquared() < SMALL_NUMBER) return false;
    Out.Normalize();
    return true;
}

bool UPMXMorphCommandComponent::ApplyCommands()
{
    if (!CommandRoot.IsValid())
    {
        UE_LOG(LogTemp, Warning, TEXT("MMDG: No morph commands loaded."));
        return false;
    }
    if (!TargetMesh)
    {
        TargetMesh = GetOwner() ? GetOwner()->FindComponentByClass<USkeletalMeshComponent>() : nullptr;
    }
    if (!TargetMesh || !TargetMesh->GetSkeletalMeshAsset())
    {
        UE_LOG(LogTemp, Warning, TEXT("MMDG: Target SkeletalMeshComponent is missing."));
        return false;
    }

    const TSharedPtr<FJsonObject>* BoneCommands = nullptr;
    if (CommandRoot->TryGetObjectField(TEXT("bone_commands"), BoneCommands) && BoneCommands && BoneCommands->IsValid())
    {
        for (const TPair<FString, TSharedPtr<FJsonValue>>& Pair : (*BoneCommands)->Values)
        {
            const int32 BoneIndex = FCString::Atoi(*Pair.Key);
            const FName* BoneName = BoneNames.Find(BoneIndex);
            const TSharedPtr<FJsonObject> Command = Pair.Value->AsObject();
            if (!BoneName || !Command.IsValid()) continue;

            const int32 RefSkeletonIndex = TargetMesh->GetBoneIndex(*BoneName);
            if (RefSkeletonIndex == INDEX_NONE)
            {
                UE_LOG(LogTemp, Warning, TEXT("MMDG: Bone not found on target skeleton: %s"), *BoneName->ToString());
                continue;
            }

            FTransform* Base = BoneBaseTransforms.Find(*BoneName);
            if (!Base)
            {
                // Capture the current component-space pose once. The caller should
                // clear this cache when changing the animation/base pose.
                const FTransform Captured = TargetMesh->GetBoneTransform(RefSkeletonIndex, FTransform::Identity);
                BoneBaseTransforms.Add(*BoneName, Captured);
                Base = BoneBaseTransforms.Find(*BoneName);
            }

            FVector Translation = FVector::ZeroVector;
            FQuat Rotation = FQuat::Identity;
            if (!ReadVector(Command, TEXT("translation"), Translation) ||
                !ReadQuaternion(Command, TEXT("rotation_xyzw"), Rotation))
            {
                UE_LOG(LogTemp, Warning, TEXT("MMDG: Invalid bone command for %s"), *BoneName->ToString());
                continue;
            }

            const FVector UnrealTranslation = SourceToUnrealTransform.TransformVector(Translation);
            const FQuat ConversionRotation = SourceToUnrealTransform.GetRotation();
            const FQuat UnrealRotation = (ConversionRotation * Rotation * ConversionRotation.Inverse()).GetNormalized();
            const FVector FinalLocation = Base->GetLocation() + UnrealTranslation;
            const FQuat FinalRotation = (UnrealRotation * Base->GetRotation()).GetNormalized();
            TargetMesh->SetBoneLocationByName(*BoneName, FinalLocation, EBoneSpaces::ComponentSpace);
            TargetMesh->SetBoneRotationByName(*BoneName, FinalRotation.Rotator(), EBoneSpaces::ComponentSpace);
        }
    }

    const TSharedPtr<FJsonObject>* VertexMorphCommands = nullptr;
    if (bApplyVertexMorphs && CommandRoot->TryGetObjectField(TEXT("vertex_morph_commands"), VertexMorphCommands) &&
        VertexMorphCommands && VertexMorphCommands->IsValid())
    {
        ApplyVertexMorphCommands(*VertexMorphCommands);
    }

    const TSharedPtr<FJsonObject>* MaterialCommands = nullptr;
    if (CommandRoot->TryGetObjectField(TEXT("material_commands"), MaterialCommands) &&
        MaterialCommands && MaterialCommands->IsValid())
    {
        ApplyMaterialCommands(*MaterialCommands);
    }
    return true;
}

void UPMXMorphCommandComponent::ApplyVertexMorphCommands(
    const TSharedPtr<FJsonObject>& MorphCommands)
{
    if (!TargetMesh || !MorphCommands.IsValid()) return;

    TSet<FName> CurrentNames;
    for (const TPair<FString, TSharedPtr<FJsonValue>>& Pair : MorphCommands->Values)
    {
        const FName MorphName(*Pair.Key);
        const double Weight = Pair.Value.IsValid() ? Pair.Value->AsNumber() : -1.0;
        if (MorphName.IsNone() || !FMath::IsFinite(Weight) || Weight < 0.0 || Weight > 1.0)
        {
            UE_LOG(LogTemp, Warning, TEXT("MMDG: Invalid vertex morph command: %s"), *Pair.Key);
            continue;
        }
        if (!TargetMesh->GetSkeletalMeshAsset()->FindMorphTarget(MorphName))
        {
            UE_LOG(LogTemp, Warning, TEXT("MMDG: Morph Target asset not found: %s"), *Pair.Key);
            continue;
        }
        TargetMesh->SetMorphTarget(MorphName, static_cast<float>(Weight));
        CurrentNames.Add(MorphName);
    }

    for (const FName& PreviousName : AppliedVertexMorphNames)
    {
        if (!CurrentNames.Contains(PreviousName))
        {
            TargetMesh->SetMorphTarget(PreviousName, 0.0f);
        }
    }
    AppliedVertexMorphNames = MoveTemp(CurrentNames);
}

void UPMXMorphCommandComponent::ApplyMaterialCommands(
    const TSharedPtr<FJsonObject>& MaterialCommands)
{
    if (!TargetMesh || !MaterialCommands.IsValid()) return;

    const int32 SlotCount = TargetMesh->GetNumMaterials();
    if (DynamicMaterials.Num() != SlotCount)
    {
        DynamicMaterials.SetNum(SlotCount);
    }

    const TCHAR* VectorFields[] = {
        TEXT("diffuse"), TEXT("specular"), TEXT("ambient"), TEXT("edge_color"),
        TEXT("texture_tint"), TEXT("sphere_tint"), TEXT("toon_tint")
    };
    const FName VectorParams[] = {
        TEXT("MMD_Diffuse"), TEXT("MMD_Specular"), TEXT("MMD_Ambient"),
        TEXT("MMD_EdgeColor"), TEXT("MMD_TextureTint"), TEXT("MMD_SphereTint"),
        TEXT("MMD_ToonTint")
    };
    const TCHAR* ScalarFields[] = { TEXT("specular_power"), TEXT("edge_size") };
    const FName ScalarParams[] = { TEXT("MMD_SpecularPower"), TEXT("MMD_EdgeSize") };

    for (const TPair<FString, TSharedPtr<FJsonValue>>& Pair : MaterialCommands->Values)
    {
        const int32 Slot = FCString::Atoi(*Pair.Key);
        if (Slot < 0 || Slot >= SlotCount) continue;
        const TSharedPtr<FJsonObject> Values = Pair.Value->AsObject();
        if (!Values.IsValid()) continue;

        UMaterialInstanceDynamic* MID = DynamicMaterials[Slot];
        if (!MID && bCreateDynamicMaterials)
        {
            MID = TargetMesh->CreateAndSetMaterialInstanceDynamic(Slot);
            DynamicMaterials[Slot] = MID;
        }
        if (!MID) continue;

        for (int32 i = 0; i < UE_ARRAY_COUNT(VectorFields); ++i)
        {
            FLinearColor Color;
            const TArray<TSharedPtr<FJsonValue>>* Array = nullptr;
            if (Values->TryGetArrayField(VectorFields[i], Array) &&
                JsonArrayToColor(Array, Color))
            {
                MID->SetVectorParameterValue(VectorParams[i], Color);
            }
        }
        for (int32 i = 0; i < UE_ARRAY_COUNT(ScalarFields); ++i)
        {
            double Number = 0.0;
            if (Values->TryGetNumberField(ScalarFields[i], Number) && FMath::IsFinite(Number))
            {
                MID->SetScalarParameterValue(ScalarParams[i], static_cast<float>(Number));
            }
        }
    }
}

void UPMXMorphCommandComponent::ClearCachedBoneBases()
{
    BoneBaseTransforms.Reset();
    if (TargetMesh)
    {
        for (const FName& MorphName : AppliedVertexMorphNames)
        {
            TargetMesh->SetMorphTarget(MorphName, 0.0f);
        }
    }
    AppliedVertexMorphNames.Reset();
}
