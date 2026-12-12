-- Widget method names of the WoW: Forever client, generated from the build's
-- Blizzard_APIDocumentationGenerated/Simple*APIDocumentation.lua files.
-- The tests' strict widget mocks refuse any method that is not listed here.
return {
    Object = [[
        AddAccessRestrictions AddForbiddenAspects AddSecretAspect CanBeAccessedInContext ClearParentKey
        GetAccessRestrictions GetDebugName GetForbiddenAspects GetInheritableForbiddenAspects GetName
        GetObjectTable GetObjectType GetParent GetParentKey HasAccessConstraints HasAnyAccessRestrictions
        HasAnyForbiddenAspects HasAnySecretAspect HasSecretAspect HasSecretValues IsForbidden IsObjectType
        IsPreventingSecretValues SetForbidden SetParentKey SetToDefaults
    ]],
    ScriptRegion = [[
        AdjustPointsOffset CanChangeProtectedState CanPropagateMouseClicks CanPropagateMouseMotion
        ClearAllPoints ClearPoint ClearPointsOffset ClearScripts CollapsesLayout CreateAnimationGroup
        EnableMouse EnableMouseMotion EnableMouseWheel FocusEnter FocusExit GetAnimationGroups GetBottom
        GetCenter GetHeight GetLeft GetNumPoints GetPoint GetPointByName GetRect GetRight
        GetRoundLayoutToNearestPixel GetScaledRect GetScript GetSize GetSourceLocation GetTop GetWidth
        HasScript Hide HookScript Intersects IsAnchoringRestricted IsAnchoringSecret IsCollapsed IsDragging
        IsMouseClickEnabled IsMouseEnabled IsMouseMotionEnabled IsMouseMotionFocus IsMouseOver
        IsMouseWheelEnabled IsProtected IsRectValid IsShown IsVisible MouseDown MouseUp SetAllPoints
        SetCollapsesLayout SetHeight SetMouseClickEnabled SetMouseMotionEnabled SetParent
        SetPassThroughButtons SetPoint SetPointsOffset SetPropagateMouseClicks SetPropagateMouseMotion
        SetRoundLayoutToNearestPixel SetScript SetShown SetSize SetWidth ShouldButtonPassThrough Show
        StopAnimating
    ]],
    Region = [[
        GetAlpha GetDrawLayer GetEffectiveScale GetScale GetVertexColor IsIgnoringParentAlpha
        IsIgnoringParentScale IsObjectLoaded SetAlpha SetAlphaFromBoolean SetDrawLayer SetIgnoreParentAlpha
        SetIgnoreParentScale SetScale SetVertexColor SetVertexColorFromBoolean
    ]],
    Frame = [[
        AbortDrag AddRoleset CanChangeAttribute ClearAlphaGradient ClearAttribute ClearAttributes
        CreateFontString CreateLine CreateMaskTexture CreateTexture CreateVectorGraphics DesaturateHierarchy
        DisableDrawLayer DoesClipChildren DoesHyperlinkPropagateToParent EnableDrawLayer EnableGamePadButton
        EnableGamePadStick EnableKeyboard ExecuteAttribute GetAlpha GetAttribute GetBoundsRect GetChildren
        GetClampRectInsets GetDontSavePosition GetEffectiveAlpha GetEffectiveScale
        GetEffectivelyFlattensRenderLayers GetFlattensRenderLayers GetFrameLevel GetFrameStrata
        GetHighestFrameLevel GetHitRectInsets GetHyperlinksEnabled GetID GetNumChildren GetNumRegions
        GetOnUpdateMode GetPropagateKeyboardInput GetRaisedFrameLevel GetRegions GetResizeBounds
        GetRolesetNames GetScale GetWindow HasAlphaGradient HasFixedFrameLevel HasFixedFrameStrata Hide
        InterceptStartDrag IsClampedToScreen IsDrawLayerEnabled IsEventRegistered IsFrameBuffer
        IsGamePadButtonEnabled IsGamePadStickEnabled IsHighlightLocked IsIgnoringChildrenForBounds
        IsIgnoringParentAlpha IsIgnoringParentScale IsKeyboardEnabled IsMovable IsObjectLoaded IsResizable
        IsRolesetFiltered IsShown IsToplevel IsUserPlaced IsUsingParentLevel IsVisible LockHighlight Lower
        Raise RegisterAllEvents RegisterEvent RegisterEventCallback RegisterForDrag RegisterUnitEvent
        RegisterUnitEventCallback RemoveRoleset ResizeToBoundsRect RotateTextures SetAlpha SetAlphaFromBoolean
        SetAlphaGradient SetAttribute SetAttributeNoHandler SetClampRectInsets SetClampedToScreen
        SetClipsChildren SetDontSavePosition SetDrawLayerEnabled SetFixedFrameLevel SetFixedFrameStrata
        SetFlattensRenderLayers SetFrameLevel SetFrameStrata SetHighlightLocked SetHitRectInsets
        SetHyperlinkPropagateToParent SetHyperlinksEnabled SetID SetIgnoreParentAlpha SetIgnoreParentScale
        SetIgnoringChildrenForBounds SetIsFrameBuffer SetMovable SetOnUpdateMode SetPropagateKeyboardInput
        SetResizable SetResizeBounds SetRolesets SetScale SetShown SetToplevel SetUserPlaced
        SetUsingParentLevel SetWindow Show StartMoving StartSizing StopMovingOrSizing UnlockHighlight
        UnregisterAllEvents UnregisterEvent
    ]],
    Button = [[
        ClearDisabledTexture ClearHighlightTexture ClearNormalTexture ClearPushedTexture Click Disable Enable
        GetButtonState GetDisabledFontObject GetDisabledTexture GetFontString GetHighlightFontObject
        GetHighlightTexture GetMotionScriptsWhileDisabled GetNormalFontObject GetNormalTexture
        GetPushedTextOffset GetPushedTexture GetText GetTextHeight GetTextWidth IsEnabled RegisterForClicks
        RegisterForMouse SetButtonState SetDisabledAtlas SetDisabledFontObject SetDisabledTexture SetEnabled
        SetFontString SetFormattedText SetHighlightAtlas SetHighlightFontObject SetHighlightTexture
        SetMotionScriptsWhileDisabled SetNormalAtlas SetNormalFontObject SetNormalTexture SetPushedAtlas
        SetPushedTextOffset SetPushedTexture SetText
    ]],
    CheckButton = [[
        GetChecked GetCheckedTexture GetDisabledCheckedTexture SetChecked SetCheckedTexture
        SetDisabledCheckedTexture
    ]],
    ScrollFrame = [[
        GetHorizontalScroll GetHorizontalScrollRange GetScrollChild GetVerticalScroll GetVerticalScrollRange
        SetHorizontalScroll SetScrollChild SetVerticalScroll UpdateScrollChildRect
    ]],
    Slider = [[
        Disable Enable GetMinMaxValues GetObeyStepOnDrag GetOrientation GetStepsPerPage GetThumbTexture
        GetValue GetValueStep IsDraggingThumb IsEnabled SetEnabled SetMinMaxValues SetObeyStepOnDrag
        SetOrientation SetStepsPerPage SetThumbTexture SetValue SetValueStep
    ]],
    StatusBar = [[
        GetFillStyle GetInterpolatedValue GetMinMaxValues GetOrientation GetRenderMode GetReverseFill
        GetRotatesTexture GetStatusBarColor GetStatusBarDesaturation GetStatusBarTexture GetTimerDuration
        GetValue IsInterpolating IsStatusBarDesaturated SetColorFill SetFillStyle SetMinMaxValues
        SetOrientation SetRenderMode SetReverseFill SetRotatesTexture SetStatusBarColor
        SetStatusBarDesaturated SetStatusBarDesaturation SetStatusBarTexture SetTimerDuration SetToTargetValue
        SetValue
    ]],
    FontString = [[
        CalculateScreenAreaFromCharacterSpan CanNonSpaceWrap CanWordWrap ClearAlphaGradient ClearText
        FindCharacterIndexAtCoordinate GetAlphaGradient GetFieldSize GetFont GetFontHeight GetFontObject
        GetIndentedWordWrap GetJustifyH GetJustifyV GetLineHeight GetMaxLines GetNumLines GetRotation
        GetScaleAnimationMode GetShadowColor GetShadowOffset GetSmoothScaling GetSpacing GetStringHeight
        GetStringWidth GetText GetTextColor GetTextScale GetUnboundedStringWidth
        GetUnboundedStringWidthForText GetWrappedWidth IsTruncated OnColorsUpdated SetAlphaGradient
        SetDesaturateEmbeddedTextures SetFixedColor SetFont SetFontHeight SetFontObject SetFormattedText
        SetIndentedWordWrap SetJustifyH SetJustifyV SetMaxLines SetNonSpaceWrap SetRotation
        SetScaleAnimationMode SetShadowColor SetShadowOffset SetSmoothScaling SetSpacing SetText SetTextColor
        SetTextHeight SetTextScale SetTextToFit SetWordWrap
    ]],
    Font = [[
        CopyFontObject GetAlpha GetFont GetFontHeight GetFontObject GetFontObjectForAlphabet
        GetIndentedWordWrap GetJustifyH GetJustifyV GetShadowColor GetShadowOffset GetSpacing GetTextColor
        SetAlpha SetFont SetFontHeight SetFontObject SetIndentedWordWrap SetJustifyH SetJustifyV
        SetShadowColor SetShadowOffset SetSpacing SetTextColor
    ]],
    Texture = [[
        AddMaskTexture ClearRadialProgressBar ClearSVG ClearTextureSlice ClearVertexOffsets GetAtlas
        GetBlendMode GetDesaturation GetHorizTile GetMaskTexture GetNumMaskTextures
        GetRadialProgressBarEndOffset GetRadialProgressBarFeather GetRadialProgressBarPercent
        GetRadialProgressBarReverse GetRadialProgressBarStartOffset GetRotation GetTexCoord
        GetTexelSnappingBias GetTexture GetTextureFileID GetTextureFilePath GetTextureSliceMargins
        GetTextureSliceMode GetVertTile GetVertexOffset IsBlockingLoadRequested IsDesaturated
        IsSnappingToPixelGrid RemoveMaskTexture ResetTexCoord SetAtlas SetBlendMode SetBlockingLoadsRequested
        SetColorTexture SetDesaturated SetDesaturation SetGradient SetHorizTile SetMask
        SetRadialProgressBarEndOffset SetRadialProgressBarFeather SetRadialProgressBarPercent
        SetRadialProgressBarReverse SetRadialProgressBarStartOffset SetRotation SetSVG SetSnapToPixelGrid
        SetSpriteSheetCell SetTexCoord SetTexelSnappingBias SetTexture SetTextureSliceMargins
        SetTextureSliceMode SetVertTile SetVertexOffset
    ]],
}
